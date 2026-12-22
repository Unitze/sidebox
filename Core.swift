import AppKit
import ApplicationServices
import SwiftUI

struct Item: Codable, Identifiable, Equatable {
  var bundle: String
  var app: String
  var title: String
  var kind = "app"
  var address = ""
  var token: String? = nil
  var active: Bool? = nil
  var id: String { token ?? key }
  var key: String { [bundle, kind, kind == "tab" ? address : title].joined(separator: "\u{0}") }
  private static let icons = NSCache<NSString, NSImage>()
  var icon: NSImage {
    if let image = Self.icons.object(forKey: bundle as NSString) { return image }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
      return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: app) ?? NSImage()
    }
    let image = NSWorkspace.shared.icon(forFile: url.path)
    Self.icons.setObject(image, forKey: bundle as NSString)
    return image
  }
}
struct GroupSet: Codable, Identifiable {
  var id = UUID()
  var name: String
  var items: [Item]
}
struct Library: Codable {
  var pins = [Item]()
  var groups = [GroupSet]()
}
func windows(_ pid: pid_t) -> [(String, AXUIElement)] {
  var list: CFTypeRef?
  AXUIElementCopyAttributeValue(
    AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &list)
  return (list as? [AXUIElement] ?? []).compactMap { window in
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value)
    guard let title = value as? String, !title.isEmpty else { return nil }
    return (title, window)
  }
}

let defaults = UserDefaults.standard
func L(_ en: String, _ ja: String) -> String {
  (defaults.string(forKey: "lang") ?? Locale.preferredLanguages.first ?? "en").hasPrefix("ja")
    ? ja : en
}
let browsers: Set<String> = [
  "com.apple.Safari", "com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac",
  "com.brave.Browser", "company.thebrowser.Browser", "dev.serafim.fast", "com.vivaldi.Vivaldi",
  "com.operasoftware.Opera", "company.thebrowser.dia", "com.kagi.kagimacOS",
  "org.chromium.Chromium",
]
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("Sidebox")
func script(_ name: String, _ args: [String]) -> String {
  guard let file = Bundle.main.path(forResource: name, ofType: "js") else { return "" }
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
  p.arguments = ["-l", "JavaScript", file] + args
  p.standardOutput = pipe
  p.standardError = FileHandle.nullDevice
  do { try p.run() } catch { return "" }
  DispatchQueue.global().asyncAfter(deadline: .now() + 12) { if p.isRunning { p.terminate() } }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
func read<T: Decodable>(_ name: String, _ fallback: T) -> T {
  defaults.data(forKey: name).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
}
func save<T: Encodable>(_ name: String, _ value: T) {
  defaults.set(try? JSONEncoder().encode(value), forKey: name)
}
struct Recent: Codable, Identifiable {
  var item: Item
  var time: Date
  var id: String { item.key }
}
extension Item {
  var saved: Item {
    var i = self
    i.token = nil
    i.active = nil
    return i
  }
  func matches(_ q: String) -> Bool {
    q.isEmpty || [app, title, address].contains { $0.localizedCaseInsensitiveContains(q) }
  }
}
@MainActor final class Model: ObservableObject {
  @Published var items = [Item]()
  @Published var query = ""
  @Published var section = 0
  @Published var current = ""
  @Published var showRows = true
  // Retain only visible app labels for the first few frames of a list-to-strip change.
  var appLabelPositions = [String: CGFloat]()
  @Published var departingLabels = [String: CGFloat]()
  @Published var labelAlpha: Double = 0
  private var transitionID = 0
  @Published var expanded = "" {
    didSet {
      guard oldValue != expanded else { return }
      transitionID += 1
      let id = transitionID
      hover = ""
      selection = 0
      departingLabels = [:]
      guard reveal, query.isEmpty, section == 0,
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      else {
        showRows = true
        return
      }
      if oldValue.isEmpty {
        departingLabels = appLabelPositions
        labelAlpha = 1
        DispatchQueue.main.async {
          guard id == self.transitionID else { return }
          withAnimation(.easeOut(duration: 0.105)) { self.labelAlpha = 0 }
        }
      }
      showRows = false
      DispatchQueue.main.asyncAfter(
        deadline: .now() + (expanded.isEmpty ? 0.18 : (oldValue.isEmpty ? 0.35 : 0.19))
      ) {
        guard self.transitionID == id else { return }
        self.departingLabels = [:]
        withAnimation(.easeInOut(duration: 0.16)) { self.showRows = true }
      }
    }
  }
  @Published var hover = ""
  @Published var message = ""
  @Published var keyboard = false
  @Published var selection = 0
  @Published var library = read("library", Library()) { didSet { save("library", library) } }
  @Published var recent = read("recent", [Recent]()) { didSet { save("recent", recent) } }
  @Published var tabs = defaults.bool(forKey: "tabs") {
    didSet {
      defaults.set(tabs, forKey: "tabs")
      refresh()
    }
  }
  @Published var undo: Item?
  @Published var pendingRemoval: GroupSet?
  @Published var draft = GroupSet(name: "", items: [])
  @Published var step = 0
  @Published var editing = false
  @Published var reveal = false
  @Published var left = true
  @Published var quick = false
  @Published var restore = [Item]()
  @Published var language =
    defaults.string(forKey: "lang")
    ?? (Locale.preferredLanguages.first?.hasPrefix("ja") == true ? "ja" : "en")
  { didSet { defaults.set(language, forKey: "lang") } }
  @Published var edge = defaults.object(forKey: "edge") as? Bool ?? true {
    didSet { defaults.set(edge, forKey: "edge") }
  }
  @Published var delay = defaults.object(forKey: "delay") as? Double ?? 0.2 {
    didSet { defaults.set(delay, forKey: "delay") }
  }
  @Published private(set) var page = 0
  @Published private(set) var previousPages: [Int] = []
  @Published private(set) var nextPages: [Int] = []
  func visitPage(_ id: Int) {
    guard page != id else { return }
    previousPages.append(page)
    nextPages.removeAll()
    page = id
  }
  func navigatePage(back: Bool) {
    if back {
      guard let id = previousPages.popLast() else { return }
      nextPages.append(page)
      page = id
    } else {
      guard let id = nextPages.popLast() else { return }
      previousPages.append(page)
      page = id
    }
    settingsSearch = ""
  }
  func startPage(_ id: Int) {
    previousPages.removeAll()
    nextPages.removeAll()
    page = id
  }
  @Published var settingsSearch = ""
  var hide: () -> Void = {}, libraryWindow: (Int) -> Void = { _ in }, resize: () -> Void = {}
  var previousApp = ""
  var generation = 0, undoID = UUID()
  var apps: [Item] { items.filter { $0.kind == "app" } }
  func children(_ b: String) -> [Item] {
    let list = items.filter { $0.bundle == b && $0.kind != "app" }
    return list.contains { $0.kind == "tab" } ? list.filter { $0.kind == "tab" } : list
  }
  var orderedApps: [Item] { apps.filter { pinned($0) } + apps.filter { !pinned($0) } }
  var shown: [Item] {
    if quick { return apps.sorted { rank($0) < rank($1) } }
    if !query.isEmpty { return items.filter { $0.matches(query) } }
    if !expanded.isEmpty { return children(expanded) }
    switch section {
    case 1:
      return recent.filter {
        $0.time >= Calendar.current.startOfDay(for: Date()).addingTimeInterval(-86400)
      }.map { $0.item }
    case 2: return library.pins
    default: return orderedApps
    }
  }
  func rank(_ i: Item) -> Int { recent.firstIndex { $0.item.bundle == i.bundle } ?? 9999 }
  func pinned(_ i: Item) -> Bool { library.pins.contains { $0.key == i.key } }
  func pin(_ i: Item) {
    if pinned(i) {
      library.pins.removeAll { $0.key == i.key }
      undo = i
      let id = UUID()
      undoID = id
      DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
        if self.undoID == id { self.undo = nil }
      }
    } else {
      library.pins.insert(i.saved, at: 0)
      undo = nil
    }
  }
  func remember(_ i: Item) {
    if recent.first?.id == i.key { return }
    recent =
      [Recent(item: i.saved, time: Date())]
      + recent.filter { $0.id != i.key && $0.time.timeIntervalSinceNow > -172800 }.prefix(149)
  }
  func reset() {
    transitionID += 1
    departingLabels = [:]
    appLabelPositions = [:]
    showRows = true
    step = 0
    expanded = ""
    selection = 0
    query = ""
    keyboard = false
    hover = ""
    message = ""
  }
  func edit(_ group: GroupSet? = nil) {
    draft = group ?? GroupSet(name: "", items: [])
    editing = group != nil
    step = 1
  }
  func store() {
    if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
      draft.name = L("Workspace", "作業セット") + " \(library.groups.count+1)"
    }
    draft.items = draft.items.map { $0.saved }
    if let i = library.groups.firstIndex(where: { $0.id == draft.id }) {
      library.groups[i] = draft
    } else {
      library.groups.append(draft)
    }
    step = 4
  }
  func refresh() {
    generation += 1
    let g = generation
    let allow = tabs
    let trusted = AXIsProcessTrusted()
    let running = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
    }
    var seen = Set<String>()
    items = running.compactMap { a in
      guard let b = a.bundleIdentifier, let n = a.localizedName, seen.insert(b).inserted else {
        return nil
      }
      return Item(bundle: b, app: n, title: n)
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    let base = apps
    let remote = allow ? Bridge.tabs() : []
    for item in base {
      guard
        let pid = running.first(where: { $0.bundleIdentifier == item.bundle })?.processIdentifier
      else { continue }
      Task {
        let result = await Task.detached { () -> ([Item], Bool) in
          var list = [Item]()
          var failed = false
          if allow && browsers.contains(item.bundle)
            && !remote.contains(where: { $0.bundle == item.bundle })
          {
            let output = script("browser", [item.bundle, "", ""])
            if let rows = try? JSONDecoder().decode([Item].self, from: Data(output.utf8)) {
              list = rows
            } else {
              failed = true
            }
          }
          if trusted {
            for (index, pair) in windows(pid).enumerated() {
              list.append(
                Item(
                  bundle: item.bundle, app: item.app, title: pair.0, kind: "window",
                  token: "\(pid):\(index)", active: index == 0))
            }
          }
          return (list, failed)
        }.value
        guard self.generation == g else { return }
        if result.1 { self.message = item.app + L(" · Check Automation", " · 自動操作を確認") }
        self.items += result.0
        if self.current == item.bundle,
          let tab = result.0.first(where: { $0.kind == "tab" && $0.active == true })
        {
          self.remember(tab)
        }
      }
    }
    items += remote
    if let tab = remote.first(where: { $0.bundle == current && $0.active == true }) {
      remember(tab)
    }
  }
  func choose(_ item: Item) {
    if item.kind == "app" && section == 0 && !quick && query.isEmpty
      && !children(item.bundle).isEmpty
    {
      expanded = item.bundle
      selection = 0
      return
    }
    hide()
    open(item)
  }
  func open(_ item: Item) {
    remember(item)
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: item.bundle).first
    if item.kind == "tab" {
      if tabs && Bridge.select(item) { return }
      Task {
        if app != nil && tabs && browsers.contains(item.bundle) {
          let r = await Task.detached {
            script("browser", [item.bundle, item.token ?? "", item.address])
          }.value
          if r == "ok" { return }
          if item.token != nil || r != "missing" {
            NSSound.beep()
            return
          }
        }
        if let url = URL(string: item.address), ["http", "https"].contains(url.scheme ?? ""),
          let browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundle)
        {
          NSWorkspace.shared.open(
            [url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil)
        }
      }
      return
    }
    if let app {
      app.unhide()
      app.activate(options: [])
      if item.kind == "window" {
        let pairs = windows(app.processIdentifier)
        if let window = pairs.enumerated().first(where: { idx, pair in
          pair.0 == item.title
            && (item.token == nil || item.token == "\(app.processIdentifier):\(idx)")
        })?.element.1 ?? pairs.first(where: { $0.0 == item.title })?.1 {
          AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
          AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
      }
    } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundle) {
      NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
  }
}

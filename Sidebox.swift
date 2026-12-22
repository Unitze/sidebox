import Carbon
import Combine
import EventKit
import SwiftUI

#if canImport(Sparkle)
  import Sparkle
#endif

final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
@main @MainActor final class Sidebox: NSObject, NSApplicationDelegate {
  static func main() {
    #if !DISTRIBUTION
      if CommandLine.arguments.contains("--self-test") {
        test()
        return
      }
    #endif
    let app = NSApplication.shared
    let delegate = Sidebox()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }
  let m = Model(), d = Desk(), keys = Keys()
  let panel = Panel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  let tip = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  // The edge hint is separate from the interactive panel and never takes focus.
  let hint = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  var panelFromLibrary = false
  var languageWatch: AnyCancellable?
  var library: NSWindow?, screen: NSScreen?, watch: AnyCancellable?
  var edgeAt: Date?, edgeSide = false, blocked = false, auto = false, away = 0, count = 0,
    version = 0
  func applicationDidFinishLaunching(_ notification: Notification) {
    try? FileManager.default.createDirectory(
      at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 448])
    for w in [panel, tip, hint] {
      w.isOpaque = false
      w.backgroundColor = .clear
      w.level = .floating
      w.hidesOnDeactivate = false
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      w.hasShadow = false
      w.isMovable = false
    }
    hint.ignoresMouseEvents = true
    panel.acceptsMouseMovedEvents = true
    tip.ignoresMouseEvents = true
    status.button?.image = MenuIcon.make()
    menu()
    languageWatch = m.$language.dropFirst().sink { [weak self] _ in
      DispatchQueue.main.async { self?.menu() }
    }
    m.hide = { [weak self] in self?.close() }
    m.libraryWindow = { [weak self] i in self?.showLibrary(i) }
    m.resize = { [weak self] in self?.size(true) }
    watch = d.$detail.removeDuplicates().sink { [weak self] _ in
      DispatchQueue.main.async { self?.showTip() }
    }
    m.restore = read("session", [Item]())
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        guard
          GetEventParameter(
            event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr
        else { return OSStatus(eventNotHandledErr) }
        let id = Int(key.id)
        MainActor.assumeIsolated { (NSApp.delegate as? Sidebox)?.hot(id) }
        return noErr
      }, 1, &spec, nil, nil)
    #if !DISTRIBUTION
      if CommandLine.arguments.contains("--preview") {
        m.restore = []
        show(true)
        preview()
        return
      }
    #endif
    #if canImport(Sparkle)
      Updates.shared.startUpdater()
    #endif
    keys.register()
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self else { return e }
      if self.keys.recording != nil, self.library?.isKeyWindow == true, self.m.page == 6 {
        self.keys.capture(e)
        return nil
      }
      // The nonactivating panel can lose key status as its field editor disappears.
      if e.keyCode == 53, self.panel.isVisible, self.m.reveal,
        self.panel.isKeyWindow || e.window === self.panel || self.panelFromLibrary
      {
        if self.m.expanded != "" {
          self.m.expanded = ""
        } else {
          self.close(returnToLibrary: self.panelFromLibrary)
        }
        return nil
      }
      guard self.panel.isKeyWindow else { return e }
      if self.m.left && self.m.step == 0 && self.m.section != 3 {
        if [125, 126].contains(e.keyCode) {
          self.cycle(e.keyCode == 125 ? 1 : -1)
          return nil
        }
        if e.keyCode == 36, let row = self.m.shown.dropFirst(self.m.selection).first {
          self.m.choose(row)
          return nil
        }
      }
      return e
    }
    Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.tick(at: NSEvent.mouseLocation, now: Date(), buttons: NSEvent.pressedMouseButtons)
      }
    }
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.second() }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(exitSession), name: NSWorkspace.willPowerOffNotification,
      object: nil)
    if CommandLine.arguments.contains("--library") {
      m.refresh()
      showLibrary(4)
    } else if !m.restore.isEmpty || !defaults.bool(forKey: "introduced") {
      show(true)
      defaults.set(true, forKey: "introduced")
    } else {
      m.refresh()
    }

  }
  func loadPanelData(_ left: Bool) {
    if left {
      m.refresh()
    } else {
      d.refreshMusic()
      d.loadQuotas()
      d.calendar()
    }
  }
  #if !DISTRIBUTION
    func loadPreview(_ left: Bool) {
      if !left && !CommandLine.arguments.contains("--empty-widgets") {
        // Unsaved events exercise two separate calendar colors without using real appointments.
        let start = Calendar.current.date(bySettingHour: 14, minute: 15, second: 0, of: Date())!
        let base =
          start > Date() ? start : Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let samples = [
          (L("Design Meeting", "デザイン会議"), NSColor.systemBlue),
          (L("Product Meeting", "プロダクト会議"), NSColor.systemPurple),
        ]
        d.events = samples.enumerated().map { index, sample in
          let calendar = EKCalendar(for: .event, eventStore: d.store)
          calendar.title = sample.0
          calendar.color = sample.1
          let event = EKEvent(eventStore: d.store)
          event.calendar = calendar
          event.title = sample.0
          event.startDate = base.addingTimeInterval(Double(index) * 3600)
          event.endDate = event.startDate.addingTimeInterval(2700)
          return event
        }
        d.quotas = ["Codex", "Claude"].enumerated().map { idx, id in
          Quota(
            id: id, used: [51, 32][idx], week: [24, 58][idx], reset: nil, weeklyReset: nil,
            time: Date().timeIntervalSince1970)
        }
        d.tracks = [
          Track(
            id: "preview", name: "Preview", title: "Example track", artist: "Sidebox",
            playing: true, position: 103, duration: 200, art: "", priority: 0)
        ]
        for i in 0...148 {
          d.log[dayKey(Calendar.current.date(byAdding: .day, value: -i, to: Date())!)] = [
            "Preview": (i * 3181) % 23500
          ]
        }
      }
      m.items = [
        ("Finder", "com.apple.finder"), ("Music", "com.apple.Music"),
        ("Chrome", "com.google.Chrome"),
        ("Arc", "company.thebrowser.Browser"), ("Yab", "dev.serafim.fast"),
        ("Notes", "com.apple.Notes"), ("Maps", "com.apple.Maps"), ("Calendar", "com.apple.iCal"),
        ("Safari", "com.apple.Safari"),
      ].map { Item(bundle: $0.1, app: $0.0, title: $0.0) }
      for n in 1...8 {
        m.items.append(
          Item(
            bundle: "com.apple.Safari", app: "Safari", title: "Example site " + String(n),
            kind: "tab", address: "https://example.org/" + String(n)))
      }
    }
  #endif
  #if !DISTRIBUTION
    func preview() {
      // Exercise the live panel and the same selection handler as a row click.
      let motion = CommandLine.arguments.contains("--motion-test")
      func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { action() }
      }
      func capture(_ name: String) {
        guard let view = panel.contentView,
          let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let url = URL(fileURLWithPath: "/private/tmp/sidebox-" + name + ".png")
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url, options: .atomic)
      }
      func sample(_ name: String) {
        guard motion else { return }
        for (i, t) in [0.04, 0.09, 0.14, 0.21, 0.38, 0.55].enumerated() {
          after(t) { capture(name + String(i)) }
        }
      }
      after(0.7) {
        capture("left")
        guard let app = self.m.apps.first(where: { !self.m.children($0.bundle).isEmpty }) else {
          return
        }
        self.m.choose(app)
        sample("flight")
      }
      after(1.6) {
        capture("expanded")
        self.m.expanded = ""
        sample("return")
      }
      after(2.3) { self.close() }
      after(2.85) {
        if motion, self.m.edge, self.m.delay > 0, let screen = self.screen {
          let edge = NSPoint(x: screen.frame.maxX - 1, y: screen.visibleFrame.midY)
          let start = Date()
          self.tick(at: edge, now: start, buttons: 1)
          precondition(self.edgeAt == nil)
          self.tick(at: edge, now: start, buttons: 0)
          self.tick(at: edge, now: start.addingTimeInterval(self.m.delay / 2), buttons: 0)
          precondition(!self.panel.isVisible)
          self.tick(at: edge, now: start.addingTimeInterval(self.m.delay + 0.001), buttons: 0)
          precondition(self.panel.isVisible && !self.m.left && self.auto)
        } else {
          self.show(false)
        }
        sample("opening")
      }
      after(3.65) {
        capture("right")
        if let preview = self.d.quotas.first {
          let bubble = NSHostingView(rootView: QuotaTip(quota: preview, remaining: true))
          bubble.frame = CGRect(origin: .zero, size: bubble.fittingSize)
          if let rep = bubble.bitmapImageRepForCachingDisplay(in: bubble.bounds) {
            bubble.cacheDisplay(in: bubble.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(
              to: URL(fileURLWithPath: "/private/tmp/sidebox-quota.png"))
          }
        }
        if motion, self.auto, let screen = self.screen {
          let outside = NSPoint(x: screen.frame.minX + 5, y: screen.visibleFrame.midY)
          for _ in 0..<3 { self.tick(at: outside, now: Date(), buttons: 0) }
          precondition(self.m.reveal)
          self.tick(at: outside, now: Date(), buttons: 0)
          precondition(!self.m.reveal)
        } else {
          self.close()
        }
        sample("closing")
      }
      after(4.25) { NSApp.terminate(nil) }
    }
  #endif
  func menu() {
    let menu = NSMenu()
    for (title, action) in [
      (L("Left panel", "左パネル"), #selector(left)), (L("Overview", "概要"), #selector(right)),
      (L("Library", "ライブラリ"), #selector(lib)), (L("Settings…", "設定…"), #selector(settings)),
    ] {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    #if canImport(Sparkle)
      menu.addItem(
        withTitle: L("Check for Updates…", "アップデートを確認…"),
        action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: ""
      )
      .target = Updates.shared
    #endif
    menu.addItem(.separator())
    menu.addItem(
      withTitle: L("Quit Sidebox", "Sideboxを終了"), action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    status.menu = menu
  }
  @objc func left() { show(true) }
  @objc func right() { show(false) }
  @objc func lib() { showLibrary(0) }
  @objc func settings() { showLibrary(4) }
  func showLibrary(_ page: Int) {
    close()
    m.settingsSearch = ""
    if library?.isVisible == true { m.visitPage(page) } else { m.startPage(page) }
    if library == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
        styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered,
        defer: false)
      w.isReleasedWhenClosed = false
      w.title = "Sidebox"
      w.titleVisibility = .hidden
      w.toolbarStyle = .unified
      w.styleMask.insert(.fullSizeContentView)
      w.contentViewController = NSHostingController(
        rootView: LibraryView(
          m: m, d: d, openPanel: { [weak self] left in self?.show(left, fromLibrary: true) },
          edit: { [weak self] group in
            self?.show(true, fromLibrary: true)
            self?.m.section = 3
            self?.m.edit(group)
          }, keys: keys))
      library = w
      w.center()
    }
    NSApp.activate(ignoringOtherApps: true)
    library?.makeKeyAndOrderFront(nil)
  }
  func cycle(_ delta: Int) {
    m.keyboard = true
    let n = max(1, m.shown.count)
    m.hover = ""
    m.selection = (m.selection + n + delta) % n
  }
  func hot(_ i: Int) {
    if i == 2 {
      if !m.quick {
        show(true, quick: true)
        m.selection = m.shown.firstIndex { $0.bundle == m.current } ?? 0
      }
      cycle(1)
    } else if m.reveal && m.left == (i == 0) {
      close()
    } else {
      show(i == 0)
    }
  }
  func show(_ left: Bool, edge: Bool = false, quick: Bool = false, fromLibrary: Bool = false) {
    panelFromLibrary = fromLibrary
    keys.recording = nil
    hint.orderOut(nil)
    panel.ignoresMouseEvents = false
    version += 1
    auto = edge
    away = 0
    screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    m.reveal = false
    m.reset()
    m.left = left
    m.quick = quick
    m.section = 0
    d.detail = ""
    d.manual = ""
    d.agenda = false
    m.current = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    #if !DISTRIBUTION
      if CommandLine.arguments.contains("--preview") {
        loadPreview(left)
      } else {
        loadPanelData(left)
      }
    #else
      loadPanelData(left)
    #endif
    size(false)
    let host = NSHostingView(rootView: EdgeView(m: m, desk: d))
    host.sizingOptions = []
    host.frame = CGRect(origin: .zero, size: panel.frame.size)
    host.autoresizingMask = [.width, .height]
    panel.contentView = host
    if edge && !left { panel.orderFrontRegardless() } else { panel.makeKeyAndOrderFront(nil) }
    panel.contentView?.layoutSubtreeIfNeeded()
    let v = version
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) {
      if self.version == v { self.m.reveal = true }
    }
  }
  func size(_ animate: Bool) {
    guard let s = screen else { return }
    var height: CGFloat = m.left ? (m.expanded.isEmpty ? 522 : 574) : 572
    if m.left && m.section == 3 {
      // Reserve space for the header and actions, then grow by complete rows.
      switch m.step {
      case 1: height = 238
      case 2: height = 660
      case 3:
        height =
          (m.draft.name.isEmpty ? 154 : 182) + 39 * CGFloat(min(8, max(1, m.draft.items.count)))
      case 4: height = 124 + 39 * CGFloat(min(11, max(1, m.draft.items.count)))
      default:
        height =
          m.library.groups.isEmpty ? 345 : min(510, 200 + 40 * CGFloat(m.library.groups.count))
      }
    }
    if m.quick { height = 340 }
    let h = min(s.visibleFrame.height, height + 96)
    let rect = NSRect(
      x: m.left ? s.frame.minX : s.frame.maxX - EdgeShape.width,
      y: round(s.visibleFrame.midY - h / 2),
      width: EdgeShape.width, height: h)
    if animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.31
        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.3, 1)
        panel.animator().setFrame(rect, display: true)
      }
    } else {
      panel.setFrame(rect, display: true)
    }
  }
  func showTip() {
    guard !d.detail.isEmpty, !m.left, m.reveal else {
      tip.orderOut(nil)
      return
    }
    if let q = d.visibleQuotas.first(where: { $0.id == d.detail }) {
      let bubble = NSHostingView(rootView: QuotaTip(quota: q, remaining: d.remaining))
      tip.contentView = bubble
      let size = bubble.fittingSize
      let anchor = d.quotaFrame
      let bounds = screen?.visibleFrame ?? panel.frame
      let x = min(
        bounds.maxX - size.width - 6,
        max(bounds.minX + 6, panel.frame.minX + anchor.midX - size.width / 2))
      let y = min(bounds.maxY - size.height - 4, panel.frame.maxY - anchor.minY + 4)
      tip.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
      tip.orderFrontRegardless()
      return
    }
    let view = NSHostingView(rootView: Detail(d: d))
    tip.contentView = view
    let height = max(60, view.fittingSize.height)
    tip.setFrame(
      NSRect(
        x: panel.frame.minX - 232, y: NSEvent.mouseLocation.y - height / 2, width: 224,
        height: height), display: true)
    tip.orderFrontRegardless()
  }
  func close(returnToLibrary: Bool = false) {
    panel.ignoresMouseEvents = true
    version += 1
    let v = version
    m.reveal = false
    d.detail = ""
    tip.orderOut(nil)
    DispatchQueue.main.asyncAfter(
      deadline: .now()
        + (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
          ? 0 : EdgeShape.collapse + 0.016)
    ) {
      if self.version == v {
        self.panel.orderOut(nil)
        self.panel.contentView = nil
        self.m.quick = false
        self.d.manual = ""
        if returnToLibrary, let library = self.library, library.isVisible {
          NSApp.activate(ignoringOtherApps: true)
          library.makeKeyAndOrderFront(nil)
        }
      }
    }
  }
  func tick(at point: NSPoint, now: Date, buttons: Int) {
    guard let s = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
    let left = point.x <= s.frame.minX + 1
    let right = point.x >= s.frame.maxX - 2
    if !left && !right || !m.edge || buttons != 0 {
      if hint.isVisible { hint.orderOut(nil) }
      edgeAt = nil
      blocked = false
    }
    if panel.isVisible {
      if m.quick {
        guard !panel.ignoresMouseEvents else { return }
        let flags = NSEvent.modifierFlags
        let k = keys.list[2].mods
        if !(flags.contains(.option) && k & UInt32(optionKey) > 0
          || flags.contains(.command) && k & UInt32(cmdKey) > 0
          || flags.contains(.control) && k & UInt32(controlKey) > 0)
        {
          let row = m.shown.dropFirst(max(0, m.selection)).first
          close()
          if let row { m.open(row) }
        }
      } else if panel.frame.contains(point) || (m.left ? left : right) && screen == s {
        away = 0
        auto = true
      } else if auto && m.reveal && buttons == 0 && m.step == 0 && !d.agenda {
        away += 1
        if away >= 4 { close() }
      }
      return
    }
    guard m.edge, !blocked, left || right, buttons == 0 else { return }
    if edgeAt == nil || left != edgeSide || screen != s {
      screen = s
      edgeSide = left
      edgeAt = now
      if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let rect = NSRect(
          x: left ? s.frame.minX : s.frame.maxX - 8, y: round(s.visibleFrame.midY - 34), width: 8,
          height: 68)
        hint.setFrame(rect, display: false)
        let view = NSHostingView(
          rootView: Capsule().fill(Color.black).frame(width: 16, height: 68).offset(
            x: left ? -4 : 4
          ).frame(width: 8, height: 68).clipped())
        view.sizingOptions = []
        view.frame = CGRect(origin: .zero, size: rect.size)
        hint.contentView = view
        hint.orderFrontRegardless()
      }
    }
    if let edgeAt, now.timeIntervalSince(edgeAt) >= m.delay {
      blocked = true
      show(left, edge: true)
    }
  }
  func second() {
    count += 1
    if let a = NSWorkspace.shared.frontmostApplication, a.activationPolicy == .regular,
      let b = a.bundleIdentifier, let name = a.localizedName
    {
      d.record(name)
      if m.previousApp != b {
        m.previousApp = b
        m.current = b
        m.remember(Item(bundle: b, app: name, title: name))
      }
    }
    if m.reveal && !m.left {
      d.refreshMusic()
      if count % 3 == 0 { d.loadQuotas() }
      if count % 60 == 0 { d.calendar() }
    }
    if !m.reveal && count % 30 == 0 && !m.tabs { m.refresh() }
    if count % 30 == 0 {
      save("activity", d.log)
      if !panel.isVisible && m.tabs { m.refresh() }
    }
    if count % 60 == 0 || count == 1 { if d.ai { Bridge.codex() } }
    if count % 10 == 0 && m.restore.isEmpty { exitSession() }
  }
  @objc func exitSession() {
    if CommandLine.arguments.contains("--preview") { return }
    save("activity", d.log)
    if m.restore.isEmpty && !m.items.isEmpty {
      let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
      let saved = m.items.filter {
        running.contains($0.bundle) && $0.kind != "window" && ($0.kind != "tab" || m.tabs)
      }.map { $0.saved }
      save("session", saved)
    }
  }
  func applicationWillTerminate(_ notification: Notification) { exitSession() }
  #if !DISTRIBUTION
    static func test() {
      let rect = CGRect(x: 0, y: 0, width: EdgeShape.width, height: 668)
      for f in 0...30 {
        let p = CGFloat(f) / 30
        let left = EdgeShape(progress: p, left: true).path(in: rect)
        let right = EdgeShape(progress: p, left: false).path(in: rect)
        precondition(abs(right.boundingRect.maxX - rect.width) < 0.001)
        precondition(abs(left.boundingRect.width - right.boundingRect.width) < 0.001)
        for x in [1, 4, 10, 20, 42, 100, 280, 315] {
          for y in stride(from: 3, through: 665, by: 5) {
            let point = CGPoint(x: CGFloat(x) + 0.03, y: CGFloat(y) + 0.03)
            precondition(
              left.contains(point) == right.contains(CGPoint(x: rect.width - point.x, y: point.y)))
          }
        }
      }
      let a = Item(
        bundle: "test", app: "Test", title: "Example", kind: "tab", address: "https://example.com",
        token: "1")
      var b = a
      b.token = "2"
      let old = Library(pins: [a.saved], groups: [GroupSet(name: "Work", items: [b.saved])])
      let data = try! JSONEncoder().encode(old)
      let decoded = try! JSONDecoder().decode(Library.self, from: data)
      precondition(decoded.pins == [a.saved] && decoded.groups.first?.items == [b.saved])
      let levels = [0, 1, 1799, 1800, 7199, 7200, 14399, 14400, 86400].map {
        ActivityLevel(seconds: $0).rawValue
      }
      precondition(levels == [0, 1, 1, 2, 2, 3, 3, 4, 4])
      let usage = Quota(id: "Codex", used: 51, week: 24, reset: 100, weeklyReset: 200, time: 10)
      precondition(usage.percent(weekly: false, remaining: true, now: 50) == 49)
      precondition(usage.percent(weekly: true, remaining: true, now: 150) == 76)
      precondition(usage.percent(weekly: false, remaining: true, now: 100) == nil)
      precondition(usage.percent(weekly: true, remaining: true, now: 200) == nil)
      let browserUsage = Quota(
        id: "Claude", used: 10, week: nil, reset: nil, weeklyReset: nil, time: 5)
      precondition(!browserUsage.hasWindows && usage.hasWindows)
      let weeklyOnly = Quota(
        id: "Claude", used: 10, week: 20, reset: 0,
        weeklyReset: Date().timeIntervalSince1970 + 3600, time: 5)
      precondition(weeklyOnly.fresh && weeklyOnly.percent(weekly: false, remaining: true) == nil)
      let sample = #"""
        {"data":{"viewer":{"login":"Sample","contributionsCollection":{
          "totalCommitContributions":7,"commitContributionsByRepository":[
            {"contributions":{"nodes":[{"occurredAt":"2026-01-01T00:00:00Z","commitCount":2}]}},
            {"contributions":{"nodes":[{"occurredAt":"2026-01-01T00:00:00Z","commitCount":4},{"occurredAt":"2026-01-03T00:00:00Z","commitCount":1}]}}
          ]}}}}
        """#
      let totals = try! GitHubCommits.parse(Data(sample.utf8), login: "sample")
      precondition(totals == ["2026-01-01": 6, "2026-01-03": 1])
      precondition((try? GitHubCommits.parse(Data(sample.utf8), login: "another")) == nil)
      let incomplete = sample.replacingOccurrences(of: "Count\":4", with: "Count\":1")
      precondition((try? GitHubCommits.parse(Data(incomplete.utf8), login: "sample")) == nil)
      precondition(
        (try? GitHubCommits.parse(Data(#"{"errors":[{"type":"FORBIDDEN"}]}"#.utf8), login: "sample"))
          == nil)
      precondition(
        [0, 1, 2, 4, 5, 9, 10].map { ActivityLevel(commits: $0).rawValue } == [0, 1, 2, 2, 3, 3, 4])
      let model = Model()
      model.startPage(4)
      model.visitPage(6)
      model.visitPage(3)
      model.navigatePage(back: true)
      precondition(model.page == 6 && model.nextPages == [3])
      model.navigatePage(back: false)
      precondition(model.page == 3 && model.previousPages == [4, 6])
      model.navigatePage(back: true)
      model.visitPage(7)
      precondition(model.nextPages.isEmpty)
      model.items = [a, b]
      model.query = "EXAMPLE.COM"
      precondition(model.shown.count == 2 && a.id != b.id && a.saved == b.saved)
      let desk = Desk()
      let browser = Track(
        id: "web", name: "web", title: "", artist: "", playing: true, position: 0, duration: 1,
        art: "", priority: 1)
      var music = browser
      music.priority = 0
      music.id = "music"
      desk.tracks = [browser, music]
      precondition(desk.track == music)
      desk.manual = "web"
      precondition(desk.track == browser)
      desk.manual = ""
      desk.tracks[1].playing = false
      precondition(desk.track == browser)
      let third = Track(
        id: "tv", name: "TV", title: "", artist: "", playing: true, position: 0, duration: 1,
        art: "",
        priority: 2)
      desk.tracks.append(third)
      precondition(desk.track == browser)
      desk.tracks[0].playing = false
      precondition(desk.track == third)
      let playback = #"""
        {"data":{"state":"playing","nowPlaying":{"name":"Test","artistName":"Artist",
        "durationInMillis":210000,"artwork":{"url":"https://example.org/{w}x{h}.{f}"}},
        "time":{"currentTime":14.5,"duration":210}}}
        """#
      let cider = try! Cider.parse(Data(playback.utf8))!
      precondition(cider.playing && cider.position == 14.5 && cider.duration == 210)
      precondition(cider.artist == "Artist" && cider.art == "https://example.org/240x240.jpg")
      let paused = try! Cider.parse(
        Data(playback.replacingOccurrences(of: "playing", with: "paused").utf8))!
      let stopped = try! Cider.parse(Data(#"{"data":{"state":"stopped","nowPlaying":null}}"#.utf8))
      precondition(!paused.playing && stopped == nil)
      desk.replaceMusic([cider], cider: true)
      desk.replaceMusic([browser], cider: false)
      precondition(desk.track == cider)
      desk.manual = browser.id
      desk.replaceMusic([cider], cider: true)
      precondition(desk.track == browser)
      desk.manual = ""
      desk.replaceMusic([paused], cider: true)
      precondition(desk.track == browser)
      desk.replaceMusic([], cider: false)
      precondition(desk.track == paused)
      desk.replaceMusic([], cider: true)
      precondition(desk.track == nil)
      precondition(
        !Quota(id: "Claude", used: 10, week: nil, reset: 0, weeklyReset: nil, time: 0).fresh)
      print("Sidebox tests passed")
    }
  #endif
}

import Foundation

enum Bridge {
  struct Feed: Codable { var time: Double, tabs: [Item], media: [Track], quotas: [Quota] }
  static func feeds() -> [Feed] {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil))
      ?? []
    return files.filter { $0.pathExtension == "feed" }.compactMap { url in
      guard let data = try? Data(contentsOf: url),
        let f = try? JSONDecoder().decode(Feed.self, from: data),
        Date().timeIntervalSince1970 - f.time < 20
      else { return nil }
      return f
    }
  }
  static func tabs() -> [Item] { feeds().flatMap { $0.tabs } }
  static func media() -> [Track] { feeds().flatMap { $0.media } }
  static func quotas() -> [Quota] {
    let files =
      (try? FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil))
      ?? []
    let local = files.filter { $0.pathExtension == "quota" }.compactMap { url -> Quota? in
      guard let data = try? Data(contentsOf: url) else { return nil }
      return try? JSONDecoder().decode(Quota.self, from: data)
    }
    var seen = Set<String>()
    return (local.filter { $0.fresh } + feeds().flatMap { $0.quotas } + local.filter { !$0.fresh })
      .filter { seen.insert($0.id).inserted }.sorted {
        $0.id < $1.id
      }
  }
  static func select(_ item: Item) -> Bool {
    guard let id = item.token ?? tabs().first(where: { $0.key == item.key })?.token,
      id.hasPrefix("ext:")
    else { return false }
    send(id, "select")
    return true
  }
  static func send(_ id: String, _ action: String) {
    let parts = id.split(separator: ":")
    guard parts.count == 3, UUID(uuidString: String(parts[1])) != nil, let tab = Int(parts[2])
    else { return }
    struct Request: Codable { var action: String, tab: Int }
    let url = support.appendingPathComponent("\(parts[1])-\(UUID().uuidString).cmd")
    try? JSONEncoder().encode(Request(action: action, tab: tab)).write(to: url, options: .atomic)
  }
}
extension Bridge {
  // Resolve optional CLI integrations on the user's Mac, including Finder launches.
  static func executable(_ name: String) -> String? {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    let nvm = home.appendingPathComponent(".nvm/versions/node")
    let versions = (try? fm.contentsOfDirectory(atPath: nvm.path)) ?? []
    let preferred =
      (try? String(
        contentsOf: home.appendingPathComponent(".nvm/alias/default"),
        encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let bins = versions.filter { $0.hasPrefix("v") }.sorted {
      if !preferred.isEmpty {
        let a = $0.hasPrefix("v" + preferred + ".")
        let b = $1.hasPrefix("v" + preferred + ".")
        if a != b { return a }
      }
      return $0.compare($1, options: .numeric) == .orderedDescending
    }.map { nvm.appendingPathComponent($0 + "/bin").path }
    let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
      .map(String.init).filter { $0.hasPrefix("/") }
    let directories =
      path + [home.appendingPathComponent(".local/bin").path] + bins
      + ["/opt/homebrew/bin", "/usr/local/bin", "/Applications/Codex.app/Contents/Resources"]
    return directories.map { $0 + "/" + name }.first(where: fm.isExecutableFile(atPath:))
  }
  static func codex() {
    guard let script = Bundle.main.path(forResource: "usage", ofType: "cjs"),
      let node = executable("node"), let cli = executable("codex")
    else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: node)
    p.arguments = [script, "codex", cli]
    p.environment = ProcessInfo.processInfo.environment.merging([
      "PATH": (node as NSString).deletingLastPathComponent
        + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    ]) { _, new in new }
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
  }
}

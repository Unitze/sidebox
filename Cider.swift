import SwiftUI

// Cider v2 issues a token after the user approves the playback scope in Cider.
enum Cider {
  static let id = "sh.cider.cider"
  static var running: Bool {
    !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
  }
  enum Failure: Error {
    case authorization, unavailable, invalid, busy
    var message: String {
      switch self {
      case .authorization: return L("Allow playback access in Cider.", "Ciderで再生のアクセスを許可してください。")
      case .unavailable: return L("Check Cider’s connectivity settings.", "Ciderの接続設定を確認してください。")
      case .invalid: return L("Cannot read Cider playback.", "Ciderの再生情報を読み取れません。")
      case .busy: return L("Wait before requesting access again.", "少し待ってから再度連携してください。")
      }
    }
  }
  struct Envelope<Value: Decodable>: Decodable { let data: Value }
  struct Grant: Decodable {
    let token: String
    let scopes: [String]
  }
  struct Playback: Decodable {
    struct Song: Decodable {
      struct Artwork: Decodable { let url: String? }
      let name: String?
      let artistName: String?
      let artwork: Artwork?
      let durationInMillis: Double?
    }
    struct Time: Decodable {
      let currentTime: Double?
      let duration: Double?
    }
    let state: String
    let nowPlaying: Song?
    let time: Time?
  }

  // Never forward a playback token to a redirected URL.
  private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.httpShouldSetCookies = false
    config.urlCache = nil
    return URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
  }()
  private static func request(_ path: String, token: String? = nil, body: String? = nil)
    async throws -> Data
  {
    let url = URL(string: "http://127.0.0.1:10767/api/v2/" + path)!
    var request = URLRequest(url: url, timeoutInterval: token == nil ? 125 : 2)
    if let token { request.setValue(token, forHTTPHeaderField: "apptoken") }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = Data(body.utf8)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await session.data(for: request)
    switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
    case 200...299: return data
    case 401, 403, 408: throw Failure.authorization
    case 409, 429: throw Failure.busy
    default: throw Failure.unavailable
    }
  }
  static func authorize() async throws -> String {
    let data = try await request(
      "auth/request", body: #"{"app_name":"Sidebox","scopes":["playback"]}"#)
    let grant = try JSONDecoder().decode(Envelope<Grant>.self, from: data).data
    guard grant.scopes.contains("playback"), !grant.token.isEmpty,
      grant.token.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw Failure.authorization }
    return grant.token
  }
  static func parse(_ data: Data) throws -> Track? {
    guard let playback = try? JSONDecoder().decode(Envelope<Playback>.self, from: data).data else {
      throw Failure.invalid
    }
    guard playback.state != "stopped", let song = playback.nowPlaying else { return nil }
    guard let name = song.name, !name.isEmpty else { throw Failure.invalid }
    let art = (song.artwork?.url ?? "").replacingOccurrences(of: "{w}", with: "240")
      .replacingOccurrences(of: "{h}", with: "240").replacingOccurrences(of: "{f}", with: "jpg")
    let duration = playback.time?.duration ?? 0
    return Track(
      id: id, name: "Cider", title: name, artist: song.artistName ?? "Cider",
      playing: playback.state == "playing", position: max(0, playback.time?.currentTime ?? 0),
      duration: duration > 0 ? duration : max(0, (song.durationInMillis ?? 0) / 1000),
      art: art.hasPrefix("https://") ? art : "", priority: 0)
  }
  static func playback(_ token: String) async throws -> Track? {
    try parse(await request("playback", token: token))
  }
  static let actions = ["playpause": "toggle", "nextTrack": "next", "previousTrack": "previous"]
  static func send(_ action: String, token: String) async throws {
    guard let name = actions[action] else { return }
    _ = try await request("playback/" + name, token: token, body: "{}")
  }
}

extension Desk {
  func connectCider() {
    guard !ciderConnecting else { return }
    guard Cider.running else {
      ciderNotice = L("Open Cider first.", "先にCiderを起動してください。")
      return
    }
    ciderConnecting = true
    ciderNotice = ""
    NSRunningApplication.runningApplications(withBundleIdentifier: Cider.id).first?.activate(
      options: [])
    Task {
      defer { ciderConnecting = false }
      do {
        let token = try await Cider.authorize()
        try await Task.detached { try TokenStore.cider.store(token) }.value
        ciderToken = token
        ciderLinked = true
        ciderNeedsAccess = false
        enabled = true
        refreshCider()
      } catch is TokenStore.Failure {
        ciderNotice = L("Cannot save to Keychain.", "キーチェーンに保存できません。")
      } catch { ciderNotice = ((error as? Cider.Failure) ?? .unavailable).message }
    }
  }
  func disconnectCider() {
    do {
      try TokenStore.cider.remove()
      ciderLinked = false
      ciderToken = nil
      ciderNeedsAccess = false
      ciderNotice = ""
      replaceMusic([], cider: true)
    } catch { ciderNotice = L("Cannot access Keychain.", "キーチェーンにアクセスできません。") }
  }
  func refreshCider() {
    guard enabled, !ciderBusy else { return }
    let running = Cider.running
    if ciderRunning != running { ciderRunning = running }
    guard running, ciderLinked, !ciderNeedsAccess else {
      if tracks.contains(where: { $0.id == Cider.id }) { replaceMusic([], cider: true) }
      return
    }
    ciderBusy = true
    Task {
      defer { ciderBusy = false }
      do {
        if ciderToken == nil {
          let token = try await Task.detached { try TokenStore.cider.read() }.value
          guard ciderLinked, enabled else { return }
          ciderToken = token
        }
        guard let token = ciderToken else { return }
        let song = try await Cider.playback(token)
        guard enabled, ciderToken == token else { return }
        if !ciderNotice.isEmpty { ciderNotice = "" }
        replaceMusic(song.map { [$0] } ?? [], cider: true)
      } catch {
        guard ciderLinked, enabled else { return }
        if error is TokenStore.Failure || (error as? Cider.Failure) == .authorization {
          ciderNeedsAccess = true
          ciderToken = nil
        }
        ciderNotice =
          error is TokenStore.Failure
          ? L("Check Keychain access.", "キーチェーンへのアクセスを確認してください。")
          : ((error as? Cider.Failure) ?? .unavailable).message
        replaceMusic([], cider: true)
      }
    }
  }
  func controlCider(_ action: String) {
    guard let token = ciderToken, Cider.running else { return }
    Task {
      do {
        try await Cider.send(action, token: token)
        refreshCider()
      } catch { ciderNotice = ((error as? Cider.Failure) ?? .unavailable).message }
    }
  }
}

struct CiderSettings: View {
  @ObservedObject var d: Desk
  var body: some View {
    LabeledContent("Cider") {
      HStack {
        if d.ciderConnecting {
          Text(L("Approve in Cider…", "Ciderで許可待ち…")).foregroundStyle(.secondary)
          ProgressView().controlSize(.small)
        } else if d.ciderLinked && !d.ciderNeedsAccess {
          Text(L("Connected", "連携中")).foregroundStyle(.secondary)
          Button(L("Disconnect", "解除")) { d.disconnectCider() }
        } else {
          Button(L("Connect…", "連携…")) { d.connectCider() }
        }
      }
    }
    if !d.ciderNotice.isEmpty { Text(d.ciderNotice).font(.caption).foregroundStyle(.secondary) }
  }
}

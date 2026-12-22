import SwiftUI

enum GitHubError: Error {
  case credentials, account, unavailable, incomplete, keychain
  var message: String {
    switch self {
    case .credentials: return L("Check the token and its permissions.", "トークンの有効期限と権限を確認してください。")
    case .account: return L("Token owner does not match username.", "ユーザー名とトークンの所有者が一致しません。")
    case .incomplete: return L("GitHub returned incomplete commit data.", "GitHubから全件を取得できませんでした。")
    case .keychain: return L("Cannot access Keychain.", "キーチェーンにアクセスできません。")
    case .unavailable:
      return L("Cannot load GitHub data. Try again later.", "GitHubに接続できません。時間をおいて再試行してください。")
    }
  }
}

enum GitHubCommits {
  struct Response: Decodable {
    struct Entry: Decodable {
      let occurredAt: String
      let commitCount: Int
    }
    struct Days: Decodable { let nodes: [Entry] }
    struct Repo: Decodable { let contributions: Days }
    struct Collection: Decodable {
      let totalCommitContributions: Int
      let commitContributionsByRepository: [Repo]
    }
    struct Viewer: Decodable {
      let login: String
      let contributionsCollection: Collection
    }
    struct Payload: Decodable { let viewer: Viewer }
    struct Issue: Decodable { let type: String? }
    let data: Payload?
    let errors: [Issue]?
  }
  struct Request: Encodable {
    let query = """
      query($from: DateTime!, $to: DateTime!) {
        viewer {
          login
          contributionsCollection(from:$from, to:$to) {
            totalCommitContributions
            commitContributionsByRepository(maxRepositories:100) {
              contributions(first:100) { nodes { occurredAt commitCount } }
            }
          }
        }
      }
      """
    let variables: [String: String]
  }
  static func day(_ date: Date) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }
  static func parse(_ data: Data, login: String) throws -> [String: Int] {
    let envelope = try JSONDecoder().decode(Response.self, from: data)
    if let errors = envelope.errors, !errors.isEmpty {
      throw errors.contains { $0.type == "FORBIDDEN" }
        ? GitHubError.credentials : GitHubError.unavailable
    }
    guard let viewer = envelope.data?.viewer else { throw GitHubError.unavailable }
    guard viewer.login.lowercased() == login.lowercased() else { throw GitHubError.account }
    let collection = viewer.contributionsCollection
    var values = [String: Int]()
    for repo in collection.commitContributionsByRepository {
      for node in repo.contributions.nodes {
        values[String(node.occurredAt.prefix(10)), default: 0] += node.commitCount
      }
    }
    guard values.values.reduce(0, +) == collection.totalCommitContributions else {
      throw GitHubError.incomplete
    }
    return values
  }
  // Two non-overlapping ranges keep each repository below GitHub's 100-node page limit.
  static func load(login: String, token: String) async throws -> [String: Int] {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 1
    let start = cal.dateInterval(of: .weekOfYear, for: Date())!.start
    let session = URLSession(configuration: .ephemeral)
    defer { session.finishTasksAndInvalidate() }
    var result = [String: Int]()
    for first in [-175, -84] {
      let from = day(cal.date(byAdding: .day, value: first, to: start)!) + "T00:00:00Z"
      let to =
        day(min(Date(), cal.date(byAdding: .day, value: first + 90, to: start)!)) + "T23:59:59Z"
      var request = URLRequest(
        url: URL(string: "https://api.github.com/graphql")!, timeoutInterval: 20)
      request.httpMethod = "POST"
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("Sidebox-macOS", forHTTPHeaderField: "User-Agent")
      request.httpBody = try JSONEncoder().encode(Request(variables: ["from": from, "to": to]))
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { throw GitHubError.unavailable }
      if http.statusCode == 401 || http.statusCode == 403 { throw GitHubError.credentials }
      guard http.statusCode == 200 else { throw GitHubError.unavailable }
      result.merge(try parse(data, login: login), uniquingKeysWith: +)
    }
    return result
  }
}

@MainActor final class GitHubActivity: ObservableObject {
  @Published var selected = defaults.bool(forKey: "showCommits") {
    didSet {
      defaults.set(selected, forKey: "showCommits")
      if selected { refresh() }
    }
  }
  @Published private(set) var login = defaults.string(forKey: "githubLogin") ?? ""
  @Published var username = defaults.string(forKey: "githubLogin") ?? ""
  @Published var token = ""
  @Published private(set) var busy = false
  @Published private(set) var error = ""
  @Published private(set) var counts: [String: Int]?
  private var updated = Date.distantPast
  func refresh(connect: Bool = false, force: Bool = false) {
    guard !busy, !CommandLine.arguments.contains("--preview") else { return }
    let name = connect ? username.trimmingCharacters(in: .whitespacesAndNewlines) : login
    guard !name.isEmpty, connect || force || updated.timeIntervalSinceNow < -900 else { return }
    let input = connect ? token.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    if connect { token = "" }
    busy = true
    error = ""
    Task {
      defer { busy = false }
      do {
        let data = try await Task.detached {
          let secret = try connect ? input : TokenStore.github.read()
          guard !secret.isEmpty,
            secret.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
          else { throw GitHubError.credentials }
          let data = try await GitHubCommits.load(login: name, token: secret)
          if connect { try TokenStore.github.store(secret) }
          return data
        }.value
        if connect {
          login = name
          username = name
          defaults.set(name, forKey: "githubLogin")
          selected = true
        }
        counts = data
        updated = Date()
      } catch is TokenStore.Failure { self.error = GitHubError.keychain.message } catch {
        self.error = ((error as? GitHubError) ?? .unavailable).message
      }
    }
  }
  func disconnect() {
    guard !busy else { return }
    do {
      try TokenStore.github.remove()
      defaults.removeObject(forKey: "githubLogin")
      selected = false
      login = ""
      username = ""
      token = ""
      counts = nil
      error = ""
      updated = .distantPast
    } catch { self.error = GitHubError.keychain.message }
  }
}

struct GitHubSettings: View {
  @ObservedObject var github: GitHubActivity
  var body: some View {
    Section {
      TextField(L("Username", "ユーザー名"), text: $github.username, prompt: Text("octocat"))
      SecureField(
        L("Personal access token", "個人用アクセストークン"), text: $github.token, prompt: Text("github_pat_…")
      )
      .onDisappear { github.token = "" }
      HStack {
        if github.busy { ProgressView().controlSize(.small) }
        if !github.login.isEmpty {
          Text("@" + github.login).foregroundStyle(.secondary).lineLimit(1)
          Button(L("Disconnect", "解除")) { github.disconnect() }
        }
        Spacer()
        Button(github.login.isEmpty ? L("Connect", "接続") : L("Update", "更新")) {
          github.refresh(connect: true)
        }
        .disabled(github.username.isEmpty || github.token.isEmpty)
      }
      if !github.error.isEmpty { Text(github.error).foregroundStyle(.secondary) }
    } header: {
      Text("GitHub")
    } footer: {
      VStack(alignment: .leading, spacing: 5) {
        Text(
          L(
            "Sidebox reads commit counts and stores your token in Keychain.",
            "コミット数の取得に使うトークンはMacのキーチェーンに保存します。"))
        Link(
          L("Create a fine-grained token", "GitHubでトークンを作成"),
          destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
      }
    }.disabled(github.busy)
  }
}

struct ActivityChooser: View {
  @ObservedObject var d: Desk
  @ObservedObject var github: GitHubActivity
  let settings: () -> Void
  var body: some View {
    VStack(spacing: 6) {
      HStack {
        Menu {
          Picker(L("Activity", "アクティビティ"), selection: $github.selected) {
            Text(L("Work time", "作業時間")).tag(false)
            Text(L("GitHub commits", "GitHub コミット数")).tag(true)
          }.pickerStyle(.inline)
          if github.selected && !github.login.isEmpty {
            Button(L("Refresh", "更新")) { github.refresh(force: true) }.disabled(github.busy)
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: github.selected ? "chevron.left.forwardslash.chevron.right" : "clock")
            Text(github.selected ? L("GitHub commits", "GitHub コミット数") : L("Work time", "作業時間"))
          }
        }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize().padding(.horizontal, 8)
          .frame(height: 24).background(dim, in: Capsule())
        Spacer()
        if github.busy {
          ProgressView().controlSize(.small)
        } else if github.selected && !github.login.isEmpty {
          Text("@" + github.login).lineLimit(1).foregroundStyle(.secondary)
        }
      }.font(.callout)
      if !github.selected {
        Heat(d: d)
      } else if github.login.isEmpty || !github.error.isEmpty {
        VStack(spacing: 8) {
          Text(
            github.error.isEmpty
              ? L("Connect GitHub in Settings", "設定でGitHubを連携してください") : github.error
          )
          .foregroundStyle(.secondary).multilineTextAlignment(.center)
          Button(L("Open Integrations", "連携設定を開く"), action: settings).buttonStyle(.bordered)
        }.frame(minHeight: 106)
      } else if let counts = github.counts {
        Heat(d: d, commits: counts)
      } else {
        Text(L("Loading commits…", "コミット数を取得中…")).foregroundStyle(.secondary).frame(height: 106)
      }
    }.onAppear { if github.selected { github.refresh() } }
      .onChange(of: github.selected) { d.detail = "" }
  }
}

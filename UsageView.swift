import SwiftUI

extension Quota {
  // Browser feeds can report a single percentage without identifying its time window.
  var hasWindows: Bool { time == 0 || week != nil || reset != nil || weeklyReset != nil }
  func percent(weekly: Bool, remaining: Bool, now: Double = Date().timeIntervalSince1970) -> Int? {
    guard now < ((weekly ? weeklyReset : reset) ?? time + 3600),
      let value = weekly ? week : used, (0...100).contains(value)
    else { return nil }
    return Int((remaining ? 100 - value : value).rounded())
  }
  func label(weekly: Bool, remaining: Bool) -> String {
    let title =
      !hasWindows
      ? L("Usage limit", "利用上限")
      : weekly ? L("Weekly limit", "週の利用上限") : L("5-hour limit", "5時間あたりの利用上限")
    guard let number = percent(weekly: weekly, remaining: remaining) else { return title + " · —" }
    return title + " · "
      + (remaining ? L("\(number)% left", "残り\(number)%") : L("\(number)% used", "使用済み\(number)%"))
  }
  static func placeholder(_ id: String) -> Quota {
    Quota(id: id, used: nil, week: nil, reset: nil, weeklyReset: nil, time: 0)
  }
}

struct QuotaStrip: View {
  @ObservedObject var d: Desk
  let settings: () -> Void
  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(d.visibleQuotas) { quota in
          GeometryReader { proxy in
            Button(action: settings) {
              ZStack {
                Circle().fill(Color(white: d.detail == quota.id ? 0.23 : 0.15))
                arc(quota, false)
                if quota.hasWindows { arc(quota, true) }
                if quota.id == "Codex" {
                  Image(systemName: "diamond.fill").font(.system(size: 10))
                } else if quota.id == "Claude" {
                  Image(systemName: "asterisk").font(.system(size: 11, weight: .bold))
                } else {
                  Text(String(quota.id.prefix(2))).font(.caption2)
                }
              }.foregroundStyle(.white.opacity(0.65)).contentShape(Circle())
            }.buttonStyle(.plain)
              .accessibilityLabel(quota.id)
              .accessibilityValue(
                quota.label(weekly: false, remaining: d.remaining)
                  + (quota.hasWindows
                    ? ", " + quota.label(weekly: true, remaining: d.remaining) : "")
              )
              .onHover { inside in
                if inside {
                  d.quotaFrame = proxy.frame(in: .global)
                  d.detail = quota.id
                } else if d.detail == quota.id {
                  d.detail = ""
                }
              }.onDisappear { if d.detail == quota.id { d.detail = "" } }
          }.frame(width: 36, height: 36)
        }
      }
    }.frame(height: 36)
  }
  func arc(_ quota: Quota, _ weekly: Bool) -> some View {
    let fraction = CGFloat(quota.percent(weekly: weekly, remaining: d.remaining) ?? 0) / 100
    let style = StrokeStyle(lineWidth: 1.8, lineCap: .round)
    let length: CGFloat = quota.hasWindows ? 0.44 : 1
    return ZStack {
      Circle().trim(from: 0, to: length).stroke(.white.opacity(0.16), style: style)
      if fraction > 0 {
        Circle().trim(from: 0, to: length * fraction).stroke(.white.opacity(0.76), style: style)
      }
    }.frame(width: 22, height: 22).rotationEffect(
      .degrees(!quota.hasWindows ? -90 : weekly ? 11 : 191))
  }
}

struct QuotaTip: View {
  let quota: Quota
  let remaining: Bool
  var body: some View {
    VStack(spacing: 3) {
      Text(quota.label(weekly: false, remaining: remaining))
      if quota.hasWindows { Text(quota.label(weekly: true, remaining: remaining)) }
      if quota.time == 0 {
        Text(quota.id + L(" · Connect in Settings", " · 設定から連携")).font(.caption).foregroundStyle(
          .secondary)
      }
    }.font(.system(size: 13)).monospacedDigit().fixedSize()
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(Color(white: 0.145), in: RoundedRectangle(cornerRadius: 16))
      .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.1)) }
      .preferredColorScheme(.dark)
  }
}

@MainActor final class ClaudeLink: ObservableObject {
  @Published var state = ""
  @Published var confirm = false
  @Published var busy = false
  func run(_ mode: String) {
    guard !busy, let file = Bundle.main.path(forResource: "claude-link", ofType: "cjs"),
      let node = Bridge.executable("node")
    else {
      state = "error"
      return
    }
    busy = true
    Task {
      state = await Task.detached {
        let p = Process()
        let output = Pipe()
        p.executableURL = URL(fileURLWithPath: node)
        p.arguments = [file, mode]
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "error" }
        let value = String(
          decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return value == "linked" || value == "off" ? value : "error"
      }.value
      busy = false
    }
  }
}

struct ClaudeSettings: View {
  @ObservedObject var link: ClaudeLink
  var body: some View {
    let linked = link.state == "linked"
    let action = linked ? L("Disconnect", "解除") : L("Connect", "連携")
    LabeledContent("Claude Code") {
      if link.busy {
        ProgressView().controlSize(.small)
      } else {
        if linked { Text(L("Connected", "連携中")).foregroundStyle(.secondary) }
        Button(action + "…") { link.confirm = true }
      }
    }.onAppear { link.run("status") }
      .alert(action + " Claude Code", isPresented: $link.confirm) {
        Button(action) { link.run(linked ? "disconnect" : "connect") }
        Button(L("Cancel", "キャンセル"), role: .cancel) {}
      } message: {
        Text(
          linked
            ? L(
              "Remove the Sidebox filter from the Claude Code status line.",
              "Claude CodeのステータスラインからSideboxの連携を外します。")
            : L(
              "Update Claude Code settings to pass status data through Sidebox. Only usage and reset times are saved locally. Your current status line is preserved.",
              "Claude Codeの設定を変更し、ステータスラインのデータをSidebox経由で既存の表示に渡します。使用率とリセット時刻だけをMacに保存します。"))
      }
    if link.state == "error" {
      Text(L("Check Claude Code settings and Node.js.", "Claude Codeの設定とNode.jsを確認してください。"))
        .foregroundStyle(.secondary)
    } else if linked {
      Text(
        L(
          "Updates after a Claude Code response on supported plans.",
          "対応プランではClaude Codeの応答後に更新されます。")
      ).foregroundStyle(.secondary).font(.caption)
    }
  }
}

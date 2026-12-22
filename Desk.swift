import EventKit
import SwiftUI
import UniformTypeIdentifiers

struct Track: Codable, Identifiable, Equatable {
  var id: String, name: String, title: String, artist: String, playing: Bool, position: Double,
    duration: Double, art: String, priority: Int
}
struct Quota: Codable, Identifiable {
  var id: String, used: Double?, week: Double?, reset: Double?, weeklyReset: Double?, time: Double
  var fresh: Bool {
    percent(weekly: false, remaining: false) != nil
      || percent(weekly: true, remaining: false) != nil
  }
}
enum Widget: String, Codable, CaseIterable, Identifiable {
  case ai, activity, calendar, music
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .ai: return "gauge.with.dots.needle.67percent"
    case .activity: return "chart.bar"
    case .calendar: return "calendar"
    case .music: return "music.note"
    }
  }
  var label: String {
    switch self {
    case .ai: return L("AI usage", "AI使用量")
    case .activity: return L("Activity", "アクティビティ")
    case .calendar: return L("Calendar", "カレンダー")
    case .music: return L("Music", "音楽")
    }
  }
}
func dayKey(_ date: Date) -> String {
  String(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))
}
@MainActor final class Desk: ObservableObject {
  @Published var order = read("widgets", Widget.allCases) { didSet { save("widgets", order) } }
  @Published var log = read("activity", [String: [String: Int]]())
  @Published var tracks = [Track]()
  @Published var ciderLinked = defaults.bool(forKey: "ciderLinked") {
    didSet { defaults.set(ciderLinked, forKey: "ciderLinked") }
  }
  @Published var ciderRunning = false
  @Published var ciderConnecting = false
  @Published var ciderNeedsAccess = false
  @Published var ciderNotice = ""
  var ciderBusy = false
  var ciderToken: String?
  @Published var manual = ""
  @Published var last = ""
  @Published var busy = false
  @Published var quotas = [Quota]()
  let github = GitHubActivity()
  let claude = ClaudeLink()
  var quotaFrame = CGRect.zero
  var visibleQuotas: [Quota] {
    let ids = ["Codex", "Claude"]
    return ids.map { name in quotas.first { $0.id == name } ?? .placeholder(name) }
      + quotas.filter { !ids.contains($0.id) }
  }
  @Published var detail = ""
  @Published var eventName = ""
  @Published var start = Date()
  @Published var notice = ""
  @Published var events = [EKEvent]()
  @Published var agenda = false
  @Published var enabled = defaults.bool(forKey: "music") {
    didSet {
      defaults.set(enabled, forKey: "music")
      if !enabled {
        tracks = []
        manual = ""
        ciderToken = nil
      }
    }
  }
  @Published var remaining = defaults.object(forKey: "remaining") as? Bool ?? true {
    didSet { defaults.set(remaining, forKey: "remaining") }
  }
  @Published var ai = defaults.bool(forKey: "ai") {
    didSet {
      defaults.set(ai, forKey: "ai")
      loadQuotas()
    }
  }
  @Published var tracking = defaults.object(forKey: "track") as? Bool ?? true {
    didSet { defaults.set(tracking, forKey: "track") }
  }
  @Published var selectedDate = Date()
  var store = EKEventStore(), stamp = [String: Date](), drag: Widget?
  var track: Track? {
    if let t = tracks.first(where: { $0.id == manual }) { return t }
    return tracks.filter { $0.playing }.sorted {
      $0.priority == $1.priority
        ? (stamp[$0.id] ?? .distantPast) > (stamp[$1.id] ?? .distantPast)
        : $0.priority < $1.priority
    }.first ?? tracks.first(where: { $0.id == last }) ?? tracks.first
  }
  func refreshMusic() {
    guard enabled else { return }
    refreshCider()
    guard !busy else { return }
    busy = true
    let active = NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }.filter {
      ["com.apple.Music", "com.spotify.client", "com.apple.TV", "com.apple.QuickTimePlayerX"]
        .contains($0)
    }
    Task {
      let list = await Task.detached {
        active.compactMap {
          try? JSONDecoder().decode(Track.self, from: Data(script("music", [$0, ""]).utf8))
        } + Bridge.media()
      }.value
      busy = false
      guard enabled else { return }
      replaceMusic(list, cider: false)
    }
  }
  func replaceMusic(_ list: [Track], cider: Bool) {
    for t in list where t.playing && !tracks.contains(where: { $0.id == t.id && $0.playing }) {
      stamp[t.id] = Date()
    }
    let combined = tracks.filter { ($0.id == Cider.id) != cider } + list
    if tracks != combined { tracks = combined }
    if !manual.isEmpty && !tracks.contains(where: { $0.id == manual }) { manual = "" }
    last = track?.id ?? ""
  }
  func control(_ action: String) {
    guard let t = track else { return }
    if t.id == Cider.id {
      controlCider(action)
    } else if t.priority != 1 {
      Task.detached { _ = script("music", [t.id, action]) }
    } else {
      Bridge.send(t.id, action)
    }
  }
  func loadQuotas() {
    quotas = ai ? Bridge.quotas() : []
  }
  func record(_ app: String) {
    guard tracking,
      [CGEventType.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel].contains(where: {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 120
      })
    else { return }
    log[dayKey(Date()), default: [:]][app, default: 0] += 1
  }
  func history(_ date: Date) -> [String: Int] { log[dayKey(date)] ?? [:] }
  func calendar(_ ask: Bool = false) {
    guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
      events = []
      if ask {
        Task {
          do {
            if try await store.requestFullAccessToEvents() {
              calendar()
            } else {
              notice = L("Allow Calendar in System Settings", "システム設定でカレンダーを許可してください")
            }
          } catch { notice = error.localizedDescription }
        }
      }
      return
    }
    let today = Calendar.current.startOfDay(for: Date())
    let predicate = store.predicateForEvents(
      withStart: today, end: Calendar.current.date(byAdding: .day, value: 2, to: today)!,
      calendars: nil)
    events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
  }
  func addEvent() {
    guard let c = store.defaultCalendarForNewEvents, !eventName.isEmpty else { return }
    let e = EKEvent(eventStore: store)
    e.calendar = c
    e.title = eventName
    e.startDate = start
    e.endDate = start.addingTimeInterval(3600)
    do {
      try store.save(e, span: .thisEvent)
      eventName = ""
      calendar()
      notice = L("Saved", "保存しました")
    } catch { notice = error.localizedDescription }
  }
  func move(_ w: Widget, _ offset: Int) {
    guard let i = order.firstIndex(of: w), order.indices.contains(i + offset) else { return }
    order.swapAt(i, i + offset)
  }
}
enum ActivityLevel: Int, CaseIterable {
  case idle, brief, regular, extended, long

  init(commits: Int) {
    switch commits {
    case ...0: self = .idle
    case 1: self = .brief
    case 2...4: self = .regular
    case 5...9: self = .extended
    default: self = .long
    }
  }
  init(seconds: Int) {
    switch seconds {
    case ...0: self = .idle
    case ..<1800: self = .brief
    case ..<7200: self = .regular
    case ..<14400: self = .extended
    default: self = .long
    }
  }

  func color(dark: Bool) -> Color {
    let darkPalette = [0x212830, 0x0e4429, 0x006d32, 0x26a641, 0x39d353]
    let lightPalette = [0xeff2f5, 0xaceebb, 0x4ac26b, 0x2da44e, 0x116329]
    let rgb = (dark ? darkPalette : lightPalette)[rawValue]
    return Color(
      .sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
}

struct Heat: View {
  @ObservedObject var d: Desk
  var compact = true
  var commits: [String: Int]?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  private var locale: Locale { Locale(identifier: L("en_US", "ja_JP")) }
  private var side: CGFloat { compact ? 8.5 : 13.5 }
  private var gap: CGFloat { compact ? 2 : 3 }
  private var font: Font { compact ? .system(size: 10) : .caption }
  private var cal: Calendar {
    var calendar = Calendar.current
    calendar.firstWeekday = 1
    return calendar
  }
  var body: some View {
    let end = cal.dateInterval(of: .weekOfYear, for: Date())!.start
    let weeks = (0..<26).map { cal.date(byAdding: .day, value: ($0 - 25) * 7, to: end)! }
    VStack(alignment: .trailing, spacing: 6) {
      ZStack(alignment: .leading) {
        Color.clear
        ForEach(weeks.indices, id: \.self) { i in
          let date = weeks[i]
          if cal.component(.day, from: date) <= 7 {
            Text(date, format: .dateTime.month(.abbreviated).locale(locale))
              .fixedSize().offset(x: min(CGFloat(i) * (side + gap), 26 * (side + gap) - gap - 22))
          }
        }
      }.frame(width: 26 * (side + gap) - gap, height: 13)
      HStack(spacing: gap) {
        VStack(spacing: gap) {
          ForEach(0..<7, id: \.self) { row in
            let date = cal.date(byAdding: .day, value: row, to: end)!
            Text(row % 2 == 1 ? date.formatted(.dateTime.weekday(.narrow).locale(locale)) : "")
              .fixedSize().frame(width: 12, height: side)
          }
        }.padding(.trailing, compact ? 1 : 3)
        ForEach(weeks, id: \.self) { week in
          VStack(spacing: gap) {
            ForEach(0..<7, id: \.self) { row in
              day(cal.date(byAdding: .day, value: row, to: week)!)
            }
          }
        }
      }
      HStack(spacing: gap) {
        Text(L("Less", "少ない")).padding(.trailing, 3)
        ForEach(ActivityLevel.allCases, id: \.rawValue) { level in
          square(level, selected: false).accessibilityHidden(true)
        }
        Text(L("More", "多い")).padding(.leading, 3)
      }.frame(height: 14)
        .help(
          commits != nil
            ? L("0 · 1 · 2–4 · 5–9 · 10+ commits", "コミット数 0・1・2〜4・5〜9・10以上")
            : L(
              "No use · Under 30 min · 30 min · 2 hr · 4 hr or more", "使用なし・30分未満・30分以上・2時間以上・4時間以上"
            ))
    }.font(font).foregroundStyle(.secondary)
      .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
  }

  private func square(_ level: ActivityLevel, selected: Bool) -> some View {
    let tile = RoundedRectangle(cornerRadius: compact ? 1.6 : 2)
    return tile.fill(level.color(dark: compact || scheme == .dark))
      .frame(width: side, height: side)
      .overlay {
        tile.strokeBorder(
          Color.primary.opacity(selected ? 1 : contrast == .increased ? 0.45 : 0.07),
          lineWidth: selected ? 1.5 : 0.5)
      }
  }

  @ViewBuilder private func day(_ date: Date) -> some View {
    let total =
      commits.map { $0[GitHubCommits.day(date), default: 0] } ?? d.history(date).values.reduce(0, +)
    let kind = commits == nil ? "day" : "commits"
    let selected = !compact && cal.isDate(date, inSameDayAs: d.selectedDate)
    if date > Date() {
      Color.clear.frame(width: side, height: side).accessibilityHidden(true)
    } else {
      Button {
        d.selectedDate = date
        if compact { d.detail = kind }
      } label: {
        square(
          commits == nil ? ActivityLevel(seconds: total) : ActivityLevel(commits: total),
          selected: selected)
      }.buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.month().day().locale(locale)))
        .accessibilityValue(
          commits == nil
            ? Duration.seconds(total).formatted() : L("\(total) commits", "\(total)件のコミット")
        )
        .onHover { inside in
          guard compact else { return }
          if inside { d.selectedDate = date }
          if inside { d.detail = kind } else if d.detail == kind { d.detail = "" }
        }
    }
  }
}
private struct CalendarEventLabel: View {
  let event: EKEvent
  var showTime = true

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(event.title ?? "").lineLimit(1)
      if showTime {
        Group {
          if event.isAllDay {
            Text(L("All day", "終日"))
          } else {
            Text("\(event.startDate, style: .time) – \(event.endDate, style: .time)")
              .monospacedDigit().minimumScaleFactor(0.85)
          }
        }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .padding(.leading, 10)
    .overlay(alignment: .leading) {
      Capsule().fill(Color(nsColor: event.calendar?.color ?? .secondaryLabelColor))
        .frame(width: 3.5).accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityHint(event.calendar?.title ?? "")
  }
}

struct Dashboard: View {
  let settings: () -> Void
  @ObservedObject var d: Desk
  var body: some View {
    HStack {
      Text(L("Overview", "概要")).fontWeight(.medium)
      Spacer()
    }
    ScrollView(showsIndicators: false) {
      VStack(spacing: 16) {
        if d.order.isEmpty {
          Text(L("Use + below to add widgets.", "下の＋からウィジェットを追加できます。")).foregroundStyle(.secondary)
            .padding(.top, 32)
        }
        ForEach(d.order) { w in
          widget(w).frame(maxWidth: .infinity, alignment: .leading)
            .onDrag {
              d.drag = w
              return NSItemProvider(object: w.rawValue as NSString)
            }
            .onDrop(of: [UTType.text], isTargeted: nil) { _ in
              guard let a = d.drag, let i = d.order.firstIndex(of: a),
                let j = d.order.firstIndex(of: w)
              else { return false }
              d.order.remove(at: i)
              d.order.insert(a, at: j)
              d.drag = nil
              return true
            }
            .contextMenu {
              Button(L("Move up", "上へ")) { d.move(w, -1) }
              Button(L("Move down", "下へ")) { d.move(w, 1) }
              Button(L("Remove", "非表示")) { d.order.removeAll { $0 == w } }
            }
        }
      }
    }
  }
  @ViewBuilder func widget(_ w: Widget) -> some View {
    switch w {
    case .ai:
      if d.ai || !d.quotas.isEmpty {
        QuotaStrip(d: d, settings: settings)
      } else {
        Button {
          d.ai = true
          Bridge.codex()
        } label: {
          Label(L("Enable AI limits", "AIの利用上限を表示"), systemImage: "circle.dotted")
        }.frame(height: 36)
      }
    case .activity: ActivityChooser(d: d, github: d.github, settings: settings)
    case .calendar:
      let upcoming = d.events.filter { $0.endDate > Date() }.prefix(2)
      let connected =
        EKEventStore.authorizationStatus(for: .event) == .fullAccess || !upcoming.isEmpty
      VStack(alignment: .leading) {
        Button {
          if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            d.calendar(true)
          } else {
            d.agenda.toggle()
          }
        } label: {
          HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading) {
              Text(
                Date(),
                format: .dateTime.day().month(.abbreviated).locale(
                  Locale(identifier: L("en_US", "ja_JP")))
              ).font(.title3.bold())
              Spacer()
              Text(
                Date(),
                format: .dateTime.weekday(.wide).locale(Locale(identifier: L("en_US", "ja_JP"))))
              Text(
                "\(d.events.filter{Calendar.current.isDateInToday($0.startDate)}.count) "
                  + L("events", "件"))
            }.padding(10).frame(width: 99, height: 94, alignment: .leading).background(
              LinearGradient(
                colors: [Color(red: 0.56, green: 0.24, blue: 0.36), .purple.opacity(0.1)],
                startPoint: .topLeading, endPoint: .bottomTrailing),
              in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 8) {
              Text(connected ? L("Upcoming", "次の予定") : L("Connect Calendar", "カレンダーを接続")).bold()
              ForEach(Array(upcoming.enumerated()), id: \.offset) { _, event in
                CalendarEventLabel(event: event)
              }
              if !connected {
                Text(L("Show upcoming events", "これからの予定を表示")).foregroundStyle(.secondary)
              } else if upcoming.isEmpty {
                Text(L("No upcoming events", "予定はありません")).foregroundStyle(.secondary)
              }
            }.frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
          }.font(.caption)
        }
        if d.agenda {
          ForEach(Array(d.events.enumerated()), id: \.offset) { _, e in
            DisclosureGroup {
              Text(
                e.startDate.formatted(.dateTime.locale(Locale(identifier: L("en_US", "ja_JP"))))
                  + " – "
                  + e.endDate.formatted(date: .omitted, time: .shortened))
              if let l = e.location { Text(l) }
              if let u = e.url, ["http", "https"].contains(u.scheme ?? "") {
                Link(u.absoluteString, destination: u)
              }
            } label: {
              CalendarEventLabel(event: e, showTime: false)
            }
          }
          TextField(L("New event", "新規予定"), text: $d.eventName)
          DatePicker("", selection: $d.start).labelsHidden().controlSize(.small)
          Button(L("Add · 1 hour", "追加・1時間")) { d.addEvent() }.disabled(d.eventName.isEmpty)
            .foregroundStyle(.blue)
        }
        if !d.notice.isEmpty { Text(d.notice).font(.caption) }
      }.padding(10).background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 20))
    case .music:
      VStack(alignment: .leading, spacing: 10) {
        if let t = d.track {
          HStack {
            if let u = URL(string: t.art), !t.art.isEmpty {
              AsyncImage(url: u) { i in
                i.resizable()
              } placeholder: {
                Color.gray
              }.frame(width: 38, height: 38).clipShape(Circle())
            }
            VStack(alignment: .leading) {
              Text(t.title).bold()
              Text(t.artist).foregroundStyle(.secondary)
            }.lineLimit(1).font(.caption)
            Spacer()
            ForEach(["previousTrack", "playpause", "nextTrack"], id: \.self) { a in
              Button {
                d.control(a)
              } label: {
                Image(
                  systemName: a == "playpause"
                    ? (t.playing ? "pause.fill" : "play.fill")
                    : (t.id == "com.apple.QuickTimePlayerX"
                      ? (a == "previousTrack" ? "gobackward.15" : "goforward.15")
                      : (a == "previousTrack" ? "backward.fill" : "forward.fill"))
                ).padding(3)
              }
            }
            if d.tracks.filter({ $0.playing }).count > 1 || !d.manual.isEmpty {
              Menu {
                ForEach(d.tracks.filter { $0.playing || $0.id == d.manual }) { s in
                  Button(s.name + " · " + s.title) { d.manual = s.id }
                }
                Button(L("Automatic", "自動")) { d.manual = "" }
              } label: {
                Image(systemName: "ellipsis.circle")
              }.menuStyle(.borderlessButton).fixedSize()
            }
          }
          HStack {
            Text(clock(t.position))
            ProgressView(
              value: min(max(0, t.position), max(1, t.duration)), total: max(1, t.duration)
            ).tint(.white)
            Text("−" + clock(t.duration - t.position))
          }.font(.caption2.monospacedDigit())
        } else {
          Text(
            d.enabled && d.ciderRunning && (!d.ciderLinked || !d.ciderNotice.isEmpty)
              ? "Cider" : L("Nothing Playing", "再生停止中")
          ).bold()
          if !d.enabled {
            Button(L("Enable music controls", "音楽操作を有効にする")) {
              d.enabled = true
              d.refreshMusic()
            }
          } else if d.ciderRunning
            && (!d.ciderLinked || d.ciderNeedsAccess || !d.ciderNotice.isEmpty)
          {
            if !d.ciderNotice.isEmpty {
              Text(d.ciderNotice).font(.caption).foregroundStyle(.secondary)
            }
            if d.ciderConnecting {
              Text(L("Approve in Cider…", "Ciderで許可待ち…"))
            } else if !d.ciderLinked || d.ciderNeedsAccess {
              Button(L("Connect Cider…", "Ciderと連携…")) { d.connectCider() }.buttonStyle(.bordered)
            } else {
              Button(L("Open Integrations", "連携設定を開く"), action: settings)
            }
          } else {
            Text(L("Start playing music to see controls here.", "音楽を再生すると操作できます。")).foregroundStyle(
              .secondary)
          }
        }
      }.frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).padding(14).background {
        if let t = d.track, !t.art.isEmpty, let url = URL(string: t.art) {
          AsyncImage(url: url) { i in
            i.resizable().scaledToFill().blur(radius: 24).opacity(0.65)
          } placeholder: {
            Color.clear
          }.id(t.title)
        }
      }.background(Color(white: 0.09)).clipShape(RoundedRectangle(cornerRadius: 20))
    }
  }
  func clock(_ v: Double) -> String {
    let s = Int(max(0, min(v, 864000)))
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}
struct Detail: View {
  @ObservedObject var d: Desk
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      if d.detail == "day" {
        Text(d.selectedDate, format: .dateTime.weekday().day().month()).bold()
        let entries = d.history(d.selectedDate)
        Text(Duration.seconds(entries.values.reduce(0, +)).formatted() + " " + L("active", "使用"))
          .foregroundStyle(.green)
        ForEach(entries.keys.sorted { entries[$0]! > entries[$1]! }.prefix(5), id: \.self) { key in
          HStack {
            Text(key)
            Spacer()
            Text(Duration.seconds(entries[key] ?? 0).formatted())
          }
        }
      } else if d.detail == "commits" {
        Text(d.selectedDate, format: .dateTime.weekday().day().month()).bold()
        let count = d.github.counts?[GitHubCommits.day(d.selectedDate)] ?? 0
        Text(L("\(count) commits", "\(count)件のコミット")).foregroundStyle(.green)
      }
    }.font(.caption).padding(14).frame(width: 224, alignment: .leading).background(
      .black, in: RoundedRectangle(cornerRadius: 17)
    ).environment(\.locale, Locale(identifier: L("en_US", "ja_JP"))).preferredColorScheme(.dark)
  }
}

import Carbon
import EventKit
import SwiftUI

#if canImport(Sparkle)
  import Sparkle
  import Combine

  @MainActor enum Updates {
    static let shared = SPUStandardUpdaterController(
      startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
  }

  @MainActor private final class UpdateStatus: ObservableObject {
    static let shared = UpdateStatus()
    @Published var canCheck = false
    @Published var automatic = false
    private init() {
      let updater = Updates.shared.updater
      updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
      updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }
  }

  private struct UpdateSettings: View {
    @ObservedObject var status = UpdateStatus.shared

    var body: some View {
      Section(L("Software Update", "ソフトウェアアップデート")) {
        LabeledContent(
          "Sidebox " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        ) {
          Button(L("Check for Updates…", "アップデートを確認…")) {
            Updates.shared.checkForUpdates(nil)
          }.disabled(!status.canCheck)
        }
        Toggle(
          L("Automatically check for updates", "アップデートを自動で確認"),
          isOn: Binding(
            get: { status.automatic },
            set: { Updates.shared.updater.automaticallyChecksForUpdates = $0 }))
      }
    }
  }
#endif

struct LibraryView: View {
  @ObservedObject var m: Model
  @ObservedObject var d: Desk
  let openPanel: (Bool) -> Void
  let edit: (GroupSet?) -> Void
  @ObservedObject var keys: Keys
  var names: [String] {
    [
      L("Workspaces", "作業セット"), L("Pinned", "ピン留め"), L("Recents", "履歴"),
      L("Widgets", "ウィジェット"), L("General", "一般"), L("Activity", "アクティビティ"),
      L("Keyboard Shortcuts", "キーボードショートカット"), L("Integrations", "連携"),
    ]
  }
  func matches(_ index: Int) -> Bool {
    let terms = [
      "workspace 作業", "pin 固定", "history 最近", "order 並べ替え",
      "settings 設定 language 言語 delay 待ち時間 edge 画面端 panel パネル 使用時間 tracking update 更新 アップデート",
      "利用日数 使用状況", "shortcut キー 左 右 切替 switch",
      "GitHub コミット token トークン Claude Code Codex AI 残量 音楽 Cider カレンダー ブラウザ タブ アクセシビリティ ウィンドウ calendar music browser tabs quota accessibility",
    ]
    return m.settingsSearch.isEmpty
      || (names[index] + " " + terms[index]).localizedCaseInsensitiveContains(m.settingsSearch)
  }
  @ViewBuilder func pages(_ indices: [Int], _ title: String) -> some View {
    let items = indices.filter(matches)
    if !items.isEmpty {
      Section(title) {
        ForEach(items, id: \.self) { i in
          Label {
            Text(names[i]).lineLimit(1)
          } icon: {
            pageIcon(i)
          }.padding(.vertical, 2).tag(i)
        }
      }
    }
  }
  func pageIcon(_ i: Int, large: Bool = false) -> some View {
    let symbols = [
      "square.stack.fill", "pin.fill", "clock.fill", "square.grid.2x2.fill",
      "gearshape", "chart.bar.fill", "keyboard.fill", "link",
    ]
    let colors: [Color] = [.indigo, .orange, .blue, .purple, .gray, .green, .gray, .blue]
    let size: CGFloat = [13, 13, 14, 12, 15, 13, 15, 14][i]
    let scale: CGFloat = large ? 2.4 : 1
    return Image(systemName: symbols[i]).resizable().scaledToFit().fontWeight(.medium)
      .frame(width: size * scale, height: size * scale).foregroundStyle(.white)
      .frame(width: 20 * scale, height: 20 * scale)
      .background(colors[i].gradient, in: RoundedRectangle(cornerRadius: large ? 12 : 6))
      .accessibilityHidden(true)
  }
  var body: some View {
    NavigationSplitView {
      sidebar.toolbar(removing: .sidebarToggle)
    } detail: {
      detail
    }.frame(minWidth: 740, minHeight: 570)
      .environment(\.locale, Locale(identifier: m.language))
      .alert(
        L("Delete workspace?", "作業セットを削除しますか？"),
        isPresented: Binding(
          get: { m.pendingRemoval != nil }, set: { if !$0 { m.pendingRemoval = nil } }),
        presenting: m.pendingRemoval
      ) { group in
        Button(L("Delete", "削除"), role: .destructive) {
          m.library.groups.removeAll { $0.id == group.id }
        }
        Button(L("Cancel", "キャンセル"), role: .cancel) {}
      } message: { group in
        Text(group.name)
      }
  }
  var sidebar: some View {
    VStack(spacing: 0) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(L("Search", "検索"), text: $m.settingsSearch).textFieldStyle(.plain)
        if !m.settingsSearch.isEmpty {
          Button {
            m.settingsSearch = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L("Clear", "消去"))
        }
      }.padding(.horizontal, 10).frame(height: 28).background(
        Color.primary.opacity(contrast == .increased ? 0.25 : 0.14), in: Capsule()
      )
      .padding(.horizontal, 10).padding(.top, 9)
      HStack {
        Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
          width: 44, height: 44)
        Text("Sidebox").font(.title3.weight(.semibold))
        Spacer()
      }.padding(.horizontal, 14).padding(.vertical, 10)
      List(selection: Binding<Int?>(get: { m.page }, set: { if let id = $0 { m.visitPage(id) } })) {
        pages([4, 6, 3, 7], L("Settings", "設定"))
        pages([0, 1, 2, 5], L("Library", "ライブラリ"))
        if !names.indices.contains(where: matches) {
          Text(L("No results", "該当する項目がありません")).foregroundStyle(.secondary)
        }
      }.listStyle(.sidebar)
      Divider()
      HStack {
        Button {
          openPanel(true)
        } label: {
          Label(L("Left Panel", "左パネル"), systemImage: "sidebar.left")
        }
        Spacer()
        Button {
          openPanel(false)
        } label: {
          Label(L("Right Panel", "右パネル"), systemImage: "sidebar.right")
        }
      }.buttonStyle(.borderless).padding(14)
    }.frame(width: 232).navigationSplitViewColumnWidth(min: 232, ideal: 232, max: 232)
  }
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.colorSchemeContrast) private var contrast
  private var widgetMotion: Animation? {
    reduce ? nil : .spring(response: 0.32, dampingFraction: 1)
  }

  var detail: some View {
    VStack(alignment: .leading, spacing: 0) {
      if [0, 1, 2, 5].contains(m.page) {
        HStack(spacing: 12) {
          Text(names[m.page]).font(.title.bold()).accessibilityAddTraits(.isHeader)
          Spacer()
          if m.page == 0 && !m.library.groups.isEmpty {
            Button {
              edit(nil)
            } label: {
              Label(L("New Workspace", "作業セットを作成"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
          }
          if m.page == 1 || m.page == 2, let item = m.undo {
            Button(L("Undo Unpin", "ピン留めを戻す")) { m.pin(item) }
          }
        }.frame(minHeight: 30).padding(.horizontal, 20).padding(.top, 12)
      }
      content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .navigationTitle("")
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button {
          m.navigatePage(back: true)
        } label: {
          Image(systemName: "chevron.backward")
        }
        .help(L("Back", "戻る")).disabled(m.previousPages.isEmpty)
        Button {
          m.navigatePage(back: false)
        } label: {
          Image(systemName: "chevron.forward")
        }
        .help(L("Forward", "進む")).disabled(m.nextPages.isEmpty)
      }
    }
    .onChange(of: m.page) { keys.recording = nil }
  }

  @ViewBuilder var content: some View {
    if m.page == 0 && m.library.groups.isEmpty {
      ContentUnavailableView {
        Label(L("No Workspaces", "作業セットはありません"), systemImage: "square.stack")
      } description: {
        Text(L("Group apps and tabs to open them together.", "よく使うアプリやタブをまとめて開けます。"))
      } actions: {
        Button(L("Create Workspace", "作業セットを作成")) { edit(nil) }.buttonStyle(.borderedProminent)
      }
    } else if m.page == 1 && m.library.pins.isEmpty {
      ContentUnavailableView {
        Label(L("No Pins", "ピン留めした項目はありません"), systemImage: "pin")
      } description: {
        Text(L("Click the pin beside an item in Recents.", "履歴の項目の右にあるピンをクリックすると、ここに表示されます。"))
      } actions: {
        Button(L("Show Recents", "履歴を表示")) { m.visitPage(2) }
      }
    } else if m.page == 2 && m.recent.isEmpty {
      ContentUnavailableView(
        L("No Recents", "履歴はありません"), systemImage: "clock",
        description: Text(L("Apps and tabs you open appear here.", "開いたアプリやタブがここに表示されます。")))
    } else {
      Form {
        switch m.page {
        case 0: workspaces
        case 1: Section { ForEach(m.library.pins) { item in line(item) } }
        case 2: Section { ForEach(m.recent) { entry in line(entry.item, time: entry.time) } }
        case 5: activity
        default:
          Section { introduction }
          switch m.page {
          case 3: widgets
          case 4: general
          case 6: shortcuts
          default: integrations
          }
        }
      }.formStyle(.grouped).toggleStyle(.switch)
        .contentMargins(.top, -8, for: .scrollContent).id(m.page)
    }
  }
  var introduction: some View {
    let hint: String
    switch m.page {
    case 3:
      hint = L(
        "Choose which widgets appear in the right panel and in what order.", "右パネルのウィジェットと表示順を選びます。"
      )
    case 6:
      hint = L(
        "Click a shortcut to change it. Press Esc to cancel.", "変更するキーをクリックします。Escでキャンセルできます。")
    case 7: hint = L("Choose what Sidebox can access on this Mac.", "Sideboxで使うアプリやデータを選びます。")
    default: hint = L("Set the language and how panels open.", "表示言語やパネルの開き方を設定します。")
    }
    return VStack(spacing: 5) {
      pageIcon(m.page, large: true).padding(.bottom, 6)
      Text(names[m.page]).font(.title.bold()).accessibilityAddTraits(.isHeader)
      Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }.padding(.vertical, 12).frame(maxWidth: .infinity)
  }
  var general: some View {
    Group {
      Section {
        Picker(L("Language", "言語"), selection: $m.language) {
          Text("English").tag("en")
          Text("日本語").tag("ja")
        }
      }
      Section(L("Panels", "パネル")) {
        Toggle(L("Open at screen edges", "画面端でパネルを開く"), isOn: $m.edge)
        LabeledContent(L("Opening delay", "開くまでの待ち時間")) {
          Slider(value: $m.delay, in: 0.05...0.8, step: 0.05).frame(maxWidth: 180)
            .accessibilityLabel(L("Opening delay", "開くまでの待ち時間"))
          Text("\(Int((m.delay*1000).rounded())) ms").monospacedDigit().frame(
            width: 60, alignment: .trailing)
        }.disabled(!m.edge)
      }
      Section(L("Activity", "アクティビティ")) {
        Toggle(L("Record app usage on this Mac", "アプリの使用時間をこのMacに記録"), isOn: $d.tracking)
        Button {
          m.visitPage(5)
        } label: {
          HStack {
            Text(L("Show Activity", "アクティビティを表示"))
            Spacer()
            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      #if canImport(Sparkle)
        UpdateSettings()
      #endif
    }
  }
  var shortcuts: some View {
    Group {
      Section {
        ForEach(0..<3, id: \.self) { i in
          let title = [
            L("Left panel", "左パネル"), L("Right panel", "右パネル"), L("Quick switch", "クイック切替"),
          ][i]
          LabeledContent(title) {
            Button {
              keys.warning = ""
              keys.recording = keys.recording == i ? nil : i
            } label: {
              Text(keys.recording == i ? L("Press keys…", "キーを入力…") : keys.list[i].label)
                .monospacedDigit().frame(minWidth: 96)
            }.tint(keys.recording == i ? Color.accentColor : nil)
          }
        }
        if !keys.warning.isEmpty {
          Label(keys.warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
      }
      Section {
        HStack {
          Spacer()
          Button(L("Restore Defaults", "デフォルトに戻す")) {
            keys.recording = nil
            keys.list = Keys.standard
            keys.register()
          }
        }
      }
    }
  }
  var widgets: some View {
    Section {
      ForEach(d.order + Widget.allCases.filter { !d.order.contains($0) }) { w in
        HStack(spacing: 12) {
          Image(systemName: w.symbol).frame(width: 20).foregroundStyle(.secondary)
          Text(w.label)
          Spacer()
          if d.order.contains(w) {
            HStack(spacing: 4) {
              ForEach([-1, 1], id: \.self) { delta in
                let up = delta < 0
                Button {
                  withAnimation(widgetMotion) { d.move(w, delta) }
                } label: {
                  Image(systemName: up ? "chevron.up" : "chevron.down").frame(width: 14, height: 16)
                }.controlSize(.small).disabled((up ? d.order.first : d.order.last) == w)
                  .help(up ? L("Move up", "上へ移動") : L("Move down", "下へ移動"))
                  .accessibilityLabel(w.label + (up ? L(" up", "を上へ") : L(" down", "を下へ")))
              }
            }
          }
          Toggle(
            w.label,
            isOn: Binding(
              get: { d.order.contains(w) },
              set: { on in
                withAnimation(widgetMotion) {
                  if on { d.order.append(w) } else { d.order.removeAll { $0 == w } }
                }
              })
          ).labelsHidden().padding(.leading, 6)
        }.frame(minHeight: 24)
      }
    } footer: {
      HStack {
        Spacer()
        Button(L("Open Right Panel", "右パネルを開く")) { openPanel(false) }
      }.padding(.top, 6)
    }
  }
  var integrations: some View {
    Group {
      Section(L("Apps and windows", "アプリとウィンドウ")) {
        Toggle(L("Browser tabs", "ブラウザタブ"), isOn: $m.tabs)
        LabeledContent(L("Window access", "ウィンドウへのアクセス")) {
          Button(L("Accessibility Settings…", "アクセシビリティ設定…")) {
            if let url = URL(
              string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            {
              NSWorkspace.shared.open(url)
            }
          }
        }
      }
      Section {
        Toggle(L("Music controls", "音楽操作"), isOn: $d.enabled)
        CiderSettings(d: d)
        LabeledContent(L("Calendar", "カレンダー")) {
          if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            Label(L("Connected", "接続済み"), systemImage: "checkmark.circle").foregroundStyle(
              .secondary)
          } else {
            Button(L("Connect…", "接続…")) { d.calendar(true) }
          }
        }
        if !d.notice.isEmpty { Text(d.notice).foregroundStyle(.secondary).font(.callout) }
        ClaudeSettings(link: d.claude)
        Toggle(L("AI usage on this Mac", "このMacでのAI使用量"), isOn: $d.ai)
        Toggle(L("Show remaining quota", "残量を表示"), isOn: $d.remaining).disabled(!d.ai).padding(
          .leading, 20)
      } header: {
        Text(L("Widgets", "ウィジェット"))
      } footer: {
        Button {
          if let url = Bundle.main.url(forResource: "Guide", withExtension: "txt") {
            NSWorkspace.shared.open(url)
          }
        } label: {
          Label(L("Integration guide", "連携ガイドを開く"), systemImage: "book")
        }
        .buttonStyle(.link).padding(.top, 6)
      }
      GitHubSettings(github: d.github)
    }
  }
  var workspaces: some View {
    Section {
      ForEach(Array(m.library.groups.enumerated()), id: \.element.id) { index, group in
        DisclosureGroup {
          ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in line(item) }
        } label: {
          HStack(spacing: 10) {
            Text(group.name).fontWeight(.medium).lineLimit(1).help(group.name)
            Text("\(group.items.count)").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button(L("Open", "開く")) { group.items.forEach(m.open) }
            Menu {
              Button(L("Edit…", "編集…")) { edit(group) }
              Button(L("Move up", "上へ移動")) { move(group, -1) }.disabled(index == 0)
              Button(L("Move down", "下へ移動")) { move(group, 1) }.disabled(
                index + 1 == m.library.groups.count)
              Divider()
              Button(L("Delete…", "削除…"), role: .destructive) { m.pendingRemoval = group }
            } label: {
              Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden).fixedSize().help(L("More", "その他"))
          }.frame(minHeight: 28)
        }
      }
    }
  }
  func move(_ group: GroupSet, _ delta: Int) {
    guard let i = m.library.groups.firstIndex(where: { $0.id == group.id }),
      m.library.groups.indices.contains(i + delta)
    else { return }
    withAnimation(widgetMotion) { m.library.groups.swapAt(i, i + delta) }
  }
  func line(_ item: Item, time: Date? = nil) -> some View {
    HStack(spacing: 12) {
      Button {
        m.open(item)
      } label: {
        HStack(spacing: 10) {
          Image(nsImage: item.icon).resizable().frame(width: 26, height: 26)
          VStack(alignment: .leading, spacing: 2) {
            Text(item.title).lineLimit(1).truncationMode(.middle)
            if let time {
              Text(
                time,
                format: .dateTime.year().month().day().hour().minute().locale(
                  Locale(identifier: m.language))
              )
              .foregroundStyle(.secondary).font(.caption)
            } else if item.kind != "app" {
              Text(item.app).foregroundStyle(.secondary).font(.caption)
            }
          }
          Spacer(minLength: 0)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).help(item.title)
      Button {
        m.pin(item)
      } label: {
        Image(systemName: m.pinned(item) ? "pin.fill" : "pin")
          .frame(width: 26, height: 26).contentShape(Rectangle())
      }.buttonStyle(.borderless)
        .help(m.pinned(item) ? L("Unpin", "ピン留めを解除") : L("Pin", "ピン留め"))
        .accessibilityLabel(m.pinned(item) ? L("Unpin", "ピン留めを解除") : L("Pin", "ピン留め"))
    }.frame(minHeight: 30)
  }
  var activity: some View {
    let days = d.log.filter { !$0.value.isEmpty }.keys.compactMap { Double($0) }.sorted()
    let history = d.history(d.selectedDate)
    return Group {
      Section {
        Heat(d: d, compact: false).padding(.vertical, 4)
        HStack(spacing: 0) {
          metric(L("Active days", "利用日数"), days.count)
          Divider()
          metric(L("Current streak", "連続日数"), streak(days, false))
          Divider()
          metric(L("Best streak", "最長記録"), streak(days, true))
        }
      }
      Section {
        DatePicker(
          L("Date", "日付"), selection: $d.selectedDate, in: ...Date(), displayedComponents: .date)
        if history.isEmpty {
          Text(
            d.tracking
              ? L("No usage on this day.", "この日の記録はありません。")
              : L("Tracking is off in General.", "「一般」で使用時間の記録がオフになっています。")
          )
          .foregroundStyle(.secondary)
        }
        ForEach(history.keys.sorted(), id: \.self) { name in
          LabeledContent(name) {
            Text(Duration.seconds(history[name] ?? 0).formatted()).monospacedDigit()
          }
        }
      }
    }
  }
  func metric(_ label: String, _ count: Int) -> some View {
    VStack(spacing: 3) {
      Text("\(count)").font(.title3.weight(.semibold)).monospacedDigit()
      Text(label).foregroundStyle(.secondary).font(.caption)
    }.frame(maxWidth: .infinity)
  }
  func streak(_ days: [Double], _ best: Bool) -> Int {
    var count = 0
    var high = 0
    var prev = Date.distantPast
    for s in days {
      let date = Date(timeIntervalSince1970: s)
      count = Calendar.current.dateComponents([.day], from: prev, to: date).day == 1 ? count + 1 : 1
      high = max(count, high)
      prev = date
    }
    return best
      ? high
      : (Calendar.current.isDateInToday(prev) || Calendar.current.isDateInYesterday(prev)
        ? count : 0)
  }
}
struct Shortcut: Codable { let code: UInt32, mods: UInt32, label: String }
@MainActor final class Keys: ObservableObject {
  static let standard = [
    Shortcut(code: 123, mods: UInt32(controlKey | optionKey), label: "⌃⌥←"),
    Shortcut(code: 124, mods: UInt32(controlKey | optionKey), label: "⌃⌥→"),
    Shortcut(code: 48, mods: UInt32(optionKey), label: "⌥Tab"),
  ]
  @Published var list = read("keys", standard)
  @Published var recording: Int?
  @Published var warning = ""
  var refs = [EventHotKeyRef]()
  func register() {
    warning = ""
    refs.forEach { UnregisterEventHotKey($0) }
    refs = []
    for (i, k) in list.enumerated() {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        k.code, k.mods, EventHotKeyID(signature: 0x5342_5831, id: UInt32(i)),
        GetApplicationEventTarget(), 0, &ref) == noErr, let ref
      {
        refs.append(ref)
      } else {
        warning = k.label + L(" unavailable", " は使用できません")
      }
    }
    save("keys", list)
  }
  func capture(_ e: NSEvent) {
    guard let i = recording else { return }
    recording = nil
    if e.keyCode == 53 { return }
    var flags: UInt32 = 0
    var text = ""
    for (mask, code, name) in [
      (NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
      (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘"),
    ] where e.modifierFlags.contains(mask) {
      flags |= UInt32(code)
      text += name
    }
    guard flags & UInt32(cmdKey | optionKey | controlKey) != 0 else {
      warning = L("Include ⌃, ⌥ or ⌘", "⌃、⌥、⌘のいずれかを含めてください")
      return
    }
    list[i] = Shortcut(
      code: UInt32(e.keyCode), mods: flags,
      label: text
        + ([48: "Tab", 123: "←", 124: "→", 125: "↓", 126: "↑", 49: "Space"][Int(e.keyCode)] ?? e
          .charactersIgnoringModifiers?.uppercased() ?? ""))
    register()
  }
}

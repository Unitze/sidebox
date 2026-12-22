import SwiftUI

let dim = Color.white.opacity(0.16)
struct Pill: View {
  let label: String
  var on = false
  var symbol = false
  let action: () -> Void
  init(_ text: String, _ selected: Bool = false, icon: Bool = false, action: @escaping () -> Void) {
    label = text
    on = selected
    symbol = icon
    self.action = action
  }
  var body: some View {
    Button(action: action) {
      Group {
        if symbol {
          Image(systemName: label).frame(width: 34, height: 34)
        } else {
          Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 11).frame(height: 30)
        }
      }
      .foregroundStyle(on ? Color.black : .white).background(on ? Color.white : dim, in: Capsule())
    }.buttonStyle(.plain)
  }
}
struct EdgeView: View {
  @ObservedObject var m: Model
  @ObservedObject var desk: Desk
  var animatedIcons: Bool { m.left && !m.quick && m.section == 0 && m.query.isEmpty }
  @Environment(\.accessibilityReduceMotion) var reduce
  @FocusState var focus: Bool
  var body: some View {
    VStack(spacing: 12) {
      if m.left { switcher } else { Dashboard(settings: { m.libraryWindow(7) }, d: desk) }
      if !m.quick {
        HStack {
          Pill("gearshape", icon: true) { m.libraryWindow(4) }
          Spacer()
          if m.left && m.step == 4 {
            Button(L("Open Workspace", "まとめて開く")) {
              m.hide()
              m.draft.items.forEach(m.open)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
          }
          Pill(L("Library", "ライブラリ")) { m.libraryWindow(0) }
          Spacer()
          if m.left && (1...3).contains(m.step) {
            Pill("xmark", icon: true) { m.step = 0 }.help(L("Cancel", "キャンセル"))
          } else {
            Pill("plus", icon: true) {
              if m.left {
                m.reset()
                m.section = 3
                m.edit()
              } else {
                m.libraryWindow(3)
              }
            }
          }
        }
      }
    }.padding(16).padding(.vertical, 48).frame(width: EdgeShape.width).frame(maxHeight: .infinity)
      .overlayPreferenceValue(IconLocations.self) { locations in
        if animatedIcons {
          IconLayer(m: m, locations: locations, viewport: locations["__viewport"])
        }
      }
      .opacity(m.reveal ? 1 : 0).animation(
        reduce
          ? nil : .easeInOut(duration: m.reveal ? 0.105 : 0.095).delay(m.reveal ? 0.065 : 0.055),
        value: m.reveal
      )
      .background(.black).clipShape(EdgeShape(progress: m.reveal ? 1 : 0, left: m.left))
      .animation(
        reduce
          ? nil
          : (m.reveal
            ? .linear(duration: EdgeShape.duration)
            : .timingCurve(0.19, 0.52, 0.54, 0.88, duration: EdgeShape.collapse)), value: m.reveal
      )

      .animation(reduce ? nil : .spring(response: 0.32, dampingFraction: 1), value: m.step)
      .font(.system(size: 13)).foregroundStyle(.white).buttonStyle(.plain).environment(
        \.locale, Locale(identifier: L("en_US", "ja_JP"))
      ).preferredColorScheme(
        .dark
      )

      .onChange(of: m.query) {
        m.selection = 0
        m.expanded = ""
      }
      .onChange(of: m.section) {
        m.keyboard = false
        m.selection = 0
        if m.step == 0 { focus = true }
      }
      .onChange(of: m.step) {
        if m.step == 0 { focus = true }
        m.resize()
      }
      .onChange(of: m.expanded) { m.resize() }
      .onChange(of: m.section) { m.resize() }
  }
  @ViewBuilder var switcher: some View {
    if !m.quick && m.step == 0 {
      TextField(L("Search", "検索"), text: $m.query).textFieldStyle(.plain).focused($focus)
        .onAppear { focus = true }
        .padding(.horizontal, 12).frame(height: 40).background(Color(white: 0.19), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.22)))
        .onSubmit {
          if let i = m.shown.dropFirst(m.selection).first,
            m.step == 0 && (m.section != 3 || !m.query.isEmpty)
          {
            m.choose(i)
          }
        }
      HStack(spacing: 5) {
        let labels = [
          L("All", "すべて"), L("Recents", "履歴"), L("Pinned", "ピン留め"), L("Workspaces", "作業セット"),
        ]
        ForEach(0..<4, id: \.self) { i in
          Pill(labels[i], m.section == i) {
            m.reset()
            m.section = i
          }
          if i < 3 { Spacer(minLength: 0) }
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
    if !m.restore.isEmpty && m.section == 0 && !m.quick && m.expanded.isEmpty && m.query.isEmpty {
      HStack {
        Text(L("Reopen last session?", "前回の作業を復元？"))
        Spacer()
        Button(L("Later", "後で")) { m.restore = [] }.foregroundStyle(.secondary).padding(
          .trailing, 4)
        Button(L("Reopen", "復元")) {
          let list = m.restore
          m.restore = []
          m.hide()
          list.forEach(m.open)
        }.foregroundStyle(.blue)
      }
    }
    if m.section == 3 && m.query.isEmpty && !m.quick {
      WorkspaceView(m: m)
    } else {
      if !m.expanded.isEmpty, let app = m.apps.first(where: { $0.bundle == m.expanded }) {
        Button {
          m.expanded = ""
        } label: {
          HStack {
            appIcon(app)
            Text(app.title)
            Spacer()
            Text("\(m.shown.count)")
            Image(systemName: "chevron.down")
          }.padding(.horizontal, 6).contentShape(Rectangle())
        }.opacity(m.showRows ? 1 : 0)
      }
      let rows = m.shown
      ScrollViewReader { proxy in
        ScrollView {
          VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
              if m.section == 1 && m.query.isEmpty && m.expanded.isEmpty && !m.quick,
                let entry = m.recent.first(where: { $0.id == item.key }),
                index == 0
                  || !Calendar.current.isDate(entry.time, inSameDayAs: m.recent[index - 1].time)
              {
                Text(
                  Calendar.current.isDateInToday(entry.time)
                    ? L("Today", "今日") : L("Yesterday", "昨日")
                ).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
              }
              row(item, index)
            }
            if m.section == 1 && m.query.isEmpty && m.expanded.isEmpty && rows.count > 8 {
              Color.clear.frame(height: 14)
            }
          }
        }.frame(maxWidth: .infinity, maxHeight: m.expanded.isEmpty ? .infinity : 318)
          .overlay {
            if rows.isEmpty {
              VStack(spacing: 8) {
                Image(
                  systemName: m.query.isEmpty
                    ? (m.section == 2 ? "pin" : "clock") : "magnifyingglass"
                ).font(.title2)
                Text(
                  !m.query.isEmpty
                    ? L("No results", "検索結果がありません")
                    : m.section == 2
                      ? L("No pins yet", "ピン留めした項目はありません") : L("No items", "項目がありません")
                ).font(.headline)
                if m.section == 2 && m.query.isEmpty {
                  Text(
                    L(
                      "Right-click an item in All and choose Pin.", "「すべて」で項目を右クリックし、\n「ピン留め」を選びます。"
                    )
                  ).foregroundStyle(.secondary).font(.callout)
                  Button(L("Show All", "すべてを表示")) { m.section = 0 }.buttonStyle(.bordered)
                }
              }.multilineTextAlignment(.center).padding(12)
            }
          }
          .overlay(alignment: .bottom) {
            if m.section == 1 && m.query.isEmpty && m.expanded.isEmpty && rows.count > 8 {
              LinearGradient(colors: [.clear, .black, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 14).allowsHitTesting(false)
            }
          }
          .transformAnchorPreference(key: IconLocations.self, value: .bounds) { locations, anchor in
            locations["__viewport"] = anchor
          }
          .opacity(m.showRows ? 1 : 0).allowsHitTesting(m.showRows).id(
            m.expanded + String(m.section)
          ).scrollIndicators(.hidden).onChange(of: m.selection) {
            if rows.indices.contains(m.selection) { proxy.scrollTo(rows[m.selection].id) }
          }
      }
      if !m.expanded.isEmpty {
        Spacer(minLength: 0).frame(maxHeight: 6)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 5.5) {
            ForEach(m.orderedApps.filter { $0.bundle != m.expanded }) { app in
              Button {
                m.expanded = m.children(app.bundle).isEmpty ? "" : app.bundle
                if m.expanded.isEmpty { m.choose(app) }
              } label: {
                appIcon(app)
              }.help(app.title)
            }
          }
        }.frame(height: 25)
      }
      if let i = m.undo {
        HStack {
          Text(L("Unpinned", "ピンを解除"))
          Spacer()
          Button(L("Undo", "元に戻す")) { m.pin(i) }.foregroundStyle(.blue)
        }
      }
      if !m.message.isEmpty {
        Button(m.message) { m.libraryWindow(4) }.font(.caption).foregroundStyle(.orange)
      }
    }
  }
  @ViewBuilder func appIcon(_ item: Item) -> some View {
    if animatedIcons {
      Color.clear.frame(width: 21, height: 21).contentShape(Rectangle())
        .anchorPreference(key: IconLocations.self, value: .bounds) { [item.bundle: $0] }
    } else {
      Image(nsImage: item.icon).resizable().frame(width: 21, height: 21)
    }
  }
  func row(_ i: Item, _ index: Int) -> some View {
    let count = i.kind == "app" ? m.children(i.bundle).count : 0
    let hot =
      m.hover == i.id
      || ((m.keyboard || m.quick || !m.query.isEmpty) && index == m.selection && m.hover.isEmpty)
    return Button {
      m.choose(i)
    } label: {
      HStack(spacing: 9) {
        if i.kind == "app" {
          appIcon(i)
        } else if i.kind == "tab" {
          SiteIcon(item: i)
        } else {
          Image(systemName: i.kind == "tab" ? "globe" : "macwindow").frame(width: 22, height: 22)
            .background(dim, in: RoundedRectangle(cornerRadius: 6))
        }
        VStack(alignment: .leading, spacing: 1) {
          Text(i.title).lineLimit(1)
          if i.kind != "app" {
            Text(URL(string: i.address)?.host ?? i.app).font(.system(size: 10)).foregroundStyle(
              .secondary
            ).lineLimit(1)
          }
        }
        Spacer(minLength: 2)
        if m.pinned(i) { Image(systemName: "pin.fill").foregroundStyle(.gray) }
        if i.kind == "app" && count > 0 && !m.quick {
          Text("\(count)").font(.caption)
          Image(systemName: "chevron.right").font(.caption2)
        }
      }.padding(.leading, i.kind == "app" || m.expanded.isEmpty ? 6 : 38).padding(.trailing, 9)
        .frame(height: 38).background(hot ? dim : .clear, in: RoundedRectangle(cornerRadius: 9))
        .animation(reduce ? nil : .easeOut(duration: 0.075), value: hot)
        .overlay(alignment: .leading) {
          if index == 0 && !m.expanded.isEmpty {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary).font(.caption)
              .padding(.leading, 14)
          }
          if i.bundle == m.current && (i.kind == "app" || i.active == true) {
            Circle().fill(.blue).frame(width: 5, height: 5).offset(x: 0)
          }
        }
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .onHover { inside in
        if inside {
          m.hover = i.id
          m.keyboard = false
        } else if m.hover == i.id {
          m.hover = ""
        }
      }
      .modifier(SwipePin(m: m, item: i))
      .contextMenu {
        Button(L("Open", "開く")) {
          m.hide()
          m.open(i)
        }
        Button(m.pinned(i) ? L("Unpin", "ピンを外す") : L("Pin", "ピン留め")) { m.pin(i) }
      }
  }
}
struct SwipePin: ViewModifier {
  @ObservedObject var m: Model
  let item: Item
  @Environment(\.accessibilityReduceMotion) var reduce
  @GestureState var offset: CGFloat = 0
  func body(content: Content) -> some View {
    content.offset(x: offset).background {
      if offset != 0 {
        HStack {
          if offset < 0 { Spacer() }
          Image(systemName: offset > 0 ? "pin" : "pin.slash").foregroundStyle(.blue)
          if offset > 0 { Spacer() }
        }
      }
    }.animation(
      reduce || offset != 0 ? nil : .spring(response: 0.26, dampingFraction: 1), value: offset
    )
    .simultaneousGesture(
      DragGesture(minimumDistance: 10).updating($offset) { v, o, _ in
        if abs(v.translation.width) > abs(v.translation.height) {
          let x = v.translation.width
          guard (x < 0) == m.pinned(item) else { return }
          let extra = max(0, abs(x) - 36)
          o = (x < 0 ? -1 : 1) * (min(abs(x), 36) + 24 * extra / (extra + 44))
        }
      }.onEnded { v in
        let x = v.translation.width
        guard abs(x) > max(10, abs(v.translation.height)) else { return }
        let projected = v.predictedEndTranslation.width
        if (x > 0 && projected > 32 && !m.pinned(item))
          || (x < 0 && projected < -32 && m.pinned(item))
        {
          m.pin(item)
        }
      })
  }
}
struct WorkspaceView: View {
  @FocusState private var naming: Bool
  var stageTitle: String {
    switch m.step {
    case 1: return m.editing ? L("Edit Workspace", "作業セットを編集") : L("New Workspace", "新規作業セット")
    case 2: return L("Choose Items", "項目を選択")
    case 3: return L("Review Items", "項目を確認")
    default: return m.draft.name
    }
  }
  @ObservedObject var m: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if m.step == 0 {
        if m.library.groups.isEmpty {
          Spacer()
          VStack(spacing: 8) {
            Image(systemName: "square.stack").font(.title2)
            Text(L("No workspaces yet", "作業セットがありません")).font(.headline)
            Button(L("Create a workspace", "作業セットを作成")) { m.edit() }.buttonStyle(.bordered)
          }.frame(maxWidth: .infinity)
          Spacer()
        } else {
          ScrollView {
            ForEach(m.library.groups) { g in
              Button {
                m.draft = g
                m.step = 4
              } label: {
                HStack {
                  Image(systemName: "square.stack")
                  Text(g.name).lineLimit(1)
                  Spacer()
                  Text("\(g.items.count)")
                  Image(systemName: "chevron.right")
                }.padding(8).contentShape(Rectangle())
              }
            }
          }
        }
      } else {
        HStack(spacing: 8) {
          Button {
            m.step = m.step == 4 ? 0 : m.step - 1
          } label: {
            Image(systemName: "chevron.backward").frame(width: 28, height: 28).background(
              dim, in: Circle())
          }.accessibilityLabel(L("Back", "戻る"))
          Text(stageTitle).font(.headline).lineLimit(1)
          Spacer(minLength: 0)
          if m.step > 1 {
            Text("\(m.draft.items.count)" + L(" selected", "件")).foregroundStyle(.secondary).font(
              .callout
            ).monospacedDigit()
          }
          if m.step == 4 {
            Button {
              m.edit(m.draft)
            } label: {
              Image(systemName: "pencil").frame(width: 28, height: 28).background(dim, in: Circle())
            }.help(L("Edit", "編集"))
          }
        }
        if m.step == 1 {
          TextField(L("Workspace name", "作業セット名"), text: $m.draft.name).textFieldStyle(.plain)
            .focused($naming)
            .padding(.horizontal, 12).frame(height: 36).background(
              dim, in: RoundedRectangle(cornerRadius: 10)
            )
            .task {
              await Task.yield()
              if m.step == 1 && !Task.isCancelled { naming = true }
            }
            .onSubmit { m.step = 2 }
          Button {
            m.draft.items = m.items
            m.step = 3
          } label: {
            Text(L("Use Current Setup", "現在の構成を使う")).frame(maxWidth: .infinity)
          }.buttonStyle(.bordered)
          Button {
            m.step = 2
          } label: {
            Text(L("Choose Items", "項目を選択")).frame(maxWidth: .infinity)
          }.buttonStyle(.borderedProminent)
          Spacer(minLength: 0)
        } else {
          if m.step != 4 && !m.draft.name.isEmpty {
            Text(m.draft.name).foregroundStyle(.secondary).lineLimit(1)
          }
          let list =
            m.step == 2
            ? m.items + m.draft.items.filter { d in !m.items.contains { $0.key == d.key } }
            : m.draft.items
          ScrollView {
            LazyVStack {
              ForEach(Array(list.enumerated()), id: \.offset) { _, i in
                let selected = m.draft.items.contains { $0.key == i.key }
                Button {
                  if m.step == 2 {
                    if selected {
                      m.draft.items.removeAll { $0.key == i.key }
                    } else {
                      m.draft.items.append(i)
                    }
                  } else {
                    m.hide()
                    m.open(i)
                  }
                } label: {
                  HStack {
                    if m.step == 2 {
                      Image(systemName: selected ? "checkmark.square.fill" : "square")
                    }
                    Image(nsImage: i.icon).resizable().frame(width: 19, height: 19)
                    Text(i.title).lineLimit(1)
                    Spacer()
                  }.padding(.vertical, 6).contentShape(Rectangle())
                }
              }
            }
          }
          if m.step == 2 {
            HStack {
              let allSelected = list.allSatisfy { item in
                m.draft.items.contains { $0.key == item.key }
              }
              Button(allSelected ? L("Deselect All", "選択を解除") : L("Select All", "すべて選択")) {
                m.draft.items = allSelected ? [] : list
              }
              Spacer()
              Button(L("Review", "確認")) { m.step = 3 }.buttonStyle(.borderedProminent).disabled(
                m.draft.items.isEmpty)
            }
          }
          if m.step == 3 {
            HStack {
              Button(L("Edit Items", "項目を編集")) { m.step = 2 }
              Spacer()
              Button(m.editing ? L("Save", "保存") : L("Create Workspace", "作成")) { m.store() }
                .buttonStyle(.borderedProminent)
            }
          }
        }
      }
    }.buttonBorderShape(.capsule).frame(
      maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
  }
}
struct SiteIcon: View {
  var item: Item
  var body: some View {
    let host = URL(string: item.address)?.host ?? item.title
    let letter = String(host.replacingOccurrences(of: "www.", with: "").prefix(1)).uppercased()
    let hue = Double(host.utf8.reduce(0) { ($0 + Int($1)) % 360 }) / 360
    Text(letter).font(.system(size: 12, weight: .bold)).frame(width: 21, height: 21).background(
      Color(hue: hue, saturation: 0.65, brightness: 0.72), in: RoundedRectangle(cornerRadius: 5))
  }
}

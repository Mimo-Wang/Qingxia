import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sidebar = false
    @State private var showingLibrary = false
    @State private var showingSettings = false
    @State private var creating = false
    @State private var addingPV = false
    @State private var tab = ReviewTab.candidates
    @State private var comparison: GameNode?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let size = proxy.size
                let wide = size.width >= 850 && size.width > size.height && !typeSize.isAccessibilitySize
                let hasSidebar = wide && size.width >= 1000
                HStack(spacing: 0) {
                    if hasSidebar && sidebar {
                        LibraryView(store: store, sidebar: true).frame(width: 260)
                        Divider()
                    }
                    workspace(wide: wide, size: size)
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            if hasSidebar { sidebar.toggle() } else { showingLibrary = true }
                        } label: {
                            Label("棋谱库", systemImage: hasSidebar ? "sidebar.left" : "books.vertical")
                        }.keyboardShortcut("o")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button { creating = true } label: { Label("新建棋谱", systemImage: "plus") }
                            .keyboardShortcut("n")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        boardMenu
                        Button { showingSettings = true } label: { Label("设置", systemImage: "gearshape") }
                            .keyboardShortcut(",")
                    }
                }
            }
            .navigationTitle(store.tree.title.isEmpty ? "青霞" : store.tree.title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $showingSettings) { SettingsView(store: store) }
        .sheet(isPresented: $showingLibrary) { LibraryView(store: store) }
        .sheet(isPresented: $creating) { NewGameView(store: store) }
        .confirmationDialog("将预览的变化加入棋谱？", isPresented: $addingPV, titleVisibility: .visible) {
            Button("加入变化") { store.addPV() }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: store.currentNode.id) { _, id in
            if comparison?.parent?.id != id { comparison = nil }
        }
    }

    private var boardMenu: some View {
        Menu {
            Toggle("复盘模式", isOn: $store.reviewMode)
            Toggle("实时分析", isOn: $store.liveAnalysis)
            Picker("热图", selection: $store.heatmap) {
                ForEach(HeatmapMode.allCases) { mode in Text(mode.label).tag(mode) }
            }
            Button("虚手") { store.pass() }
        } label: { Label("棋盘选项", systemImage: "square.grid.3x3") }
    }

    @ViewBuilder private func workspace(wide: Bool, size: CGSize) -> some View {
        if wide {
            HStack(spacing: 0) {
                GeometryReader { proxy in
                    let edge = max(230, min(proxy.size.width - 24, proxy.size.height - 154))
                    ScrollView {
                        board(edge).frame(maxWidth: .infinity, minHeight: proxy.size.height - 12)
                    }
                }
                Divider()
                ScrollView { panel }.frame(width: min(420, max(322, size.width * 0.305)))
            }
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 4) {
                        board(max(180, min(size.width - 20, size.height * 0.63))).id("board")
                        panel
                    }.frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
                .onChange(of: store.selectedCandidate?.move) { _, choice in
                    if choice != nil { scroll.scrollTo("board", anchor: .top) }
                }
                .onChange(of: comparison?.id) { _, node in
                    if node != nil { scroll.scrollTo("board", anchor: .top) }
                }
            }
        }
    }

    private var panel: some View {
        AnalysisPanel(store: store, tab: $tab, comparison: $comparison)
            .padding(12).frame(maxWidth: 850)
    }

    private func board(_ edge: CGFloat) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Circle().fill(store.nextColor == .black ? Color.black : .white)
                    .overlay(Circle().stroke(.gray.opacity(0.65))).frame(width: 15, height: 15)
                Text(store.nextColor == .black ? "黑走" : "白走").bold()
                Text("\(store.boardSize) 路 · 贴 \(store.komi, specifier: "%.1f")")
                Spacer(minLength: 0)
                if store.heatmap != .none { Text(store.heatmap.label) }
                Button(store.reviewMode ? "复盘" : "落子") { store.reviewMode.toggle() }
                    .buttonStyle(.bordered).controlSize(.small)
            }.font(.subheadline)
            BoardView(store: store).frame(width: edge, height: edge)
                .shadow(color: .black.opacity(0.13), radius: 5, y: 3)
            contextBar
            if store.selectedCandidate != nil && store.pendingMove == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(store.pvMoves.enumerated()), id: \.offset) { index, move in
                            Text("\(index + 1). \(ReviewStyle.move(move, size: store.boardSize))")
                        }
                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            navigation
        }.frame(width: edge).padding(.vertical, 6)
    }

    @ViewBuilder private var contextBar: some View {
        if let move = store.pendingMove {
            VStack(spacing: 3) {
                HStack {
                    Text(ReviewStyle.move(move, size: store.boardSize)).bold()
                    Spacer(minLength: 0)
                    Button("取消") { store.cancelMove() }
                    Button("试算") { store.analyzePending() }.disabled(!store.isEngineReady)
                    Button("落子") { store.confirmMove() }.buttonStyle(.borderedProminent)
                }
                if let root = store.pendingResponse?.rootInfo {
                    Text("试算 · 黑胜率 \(ReviewStyle.percent(root.winrate)) · 黑目差 \(ReviewStyle.score(root.scoreLead))")
                }
            }.font(.subheadline).buttonStyle(.bordered)
        } else if let choice = store.selectedCandidate {
            HStack {
                Text("预览 \(choice.move)").bold()
                Spacer(minLength: 0)
                Button("收起") { store.select(nil) }
                Button("落子") { store.playSelected() }
                Button("加入变化") { addingPV = true }.disabled(store.pvMoves.isEmpty)
            }.font(.subheadline).buttonStyle(.bordered)
        } else {
            HStack {
                Text(store.reviewMode ? "点按预选，再点确认" : "点按直接落子")
                Spacer(minLength: 0)
                Text("提子  黑 \(store.position.captures[Stone.black.rawValue] ?? 0) · 白 \(store.position.captures[Stone.white.rawValue] ?? 0)")
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private var navigation: some View {
        VStack(spacing: 0) {
            Slider(value: Binding(get: { Double(store.currentTurn) }, set: { store.seek(Int($0.rounded())) }),
                   in: 0...Double(max(1, store.totalTurns)), step: 1)
                .disabled(store.totalTurns == 0).accessibilityLabel("手数")
            HStack(spacing: 0) {
                navButton("起点", "backward.end.fill", .upArrow, store.currentTurn == 0) { store.seek(0) }
                navButton("上一手", "chevron.left", .leftArrow, store.currentTurn == 0) { store.step(-1) }
                Spacer(minLength: 0)
                Text("\(store.currentTurn) / \(store.totalTurns)").font(.subheadline.monospacedDigit().bold())
                Spacer(minLength: 0)
                navButton("下一手", "chevron.right", .rightArrow, store.currentTurn >= store.totalTurns) { store.step(1) }
                navButton("终点", "forward.end.fill", .downArrow, store.currentTurn >= store.totalTurns) { store.seek(store.totalTurns) }
            }
        }
    }

    private func navButton(_ title: String, _ icon: String, _ key: KeyEquivalent, _ disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(title).keyboardShortcut(key, modifiers: []).disabled(disabled)
    }
}

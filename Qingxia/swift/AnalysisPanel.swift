import SwiftUI

enum ReviewTab: String, CaseIterable {
    case candidates = "候选", mistakes = "恶手", tree = "棋谱树"
}

struct AnalysisPanel: View {
    @ObservedObject var store: GameStore
    @ObservedObject var models = ModelManager.shared
    @Binding var tab: ReviewTab
    @Binding var comparison: GameNode?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                engineStatus
                evaluation
                controls
            }.reviewCard()
            TrendView(store: store).reviewCard()
            Picker("复盘工具", selection: $tab) {
                ForEach(ReviewTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            switch tab {
            case .candidates:
                if let node = comparison, node.parent === store.currentNode {
                    HStack {
                        Text("实战 \(ReviewStyle.move(node.move, size: store.boardSize))").bold()
                        Spacer()
                        Button("查看实战") { store.jump(to: node) }
                    }.font(.subheadline).reviewCard()
                }
                CandidateListView(store: store)
            case .mistakes: mistakes.reviewCard()
            case .tree: VariationView(store: store).reviewCard()
            }
        }
    }

    private var engineStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if store.engineStarting || store.isAnalyzing {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().fill(store.isEngineReady ? Color.green : .orange).frame(width: 8, height: 8)
                }
                Text(store.statusText).font(.caption)
                Spacer()
                if store.reducedBudget { Label("降载", systemImage: "thermometer.medium").font(.caption) }
            }
            if let error = store.engineError {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
            if models.isBusy {
                Text(models.status).font(.caption).foregroundStyle(.secondary)
                if let progress = models.progress { ProgressView(value: progress) }
                else { ProgressView() }
            } else if !store.isEngineReady && !store.engineStarting {
                Button("重试启动") { store.retryEngine() }.font(.subheadline)
            }
        }
    }

    private var evaluation: some View {
        let root = store.currentRoot
        let rate = root?.winrate
        return VStack(spacing: 7) {
            HStack {
                Text("黑 \(ReviewStyle.percent(rate))")
                Spacer()
                Text("白 \(ReviewStyle.percent(rate.map { 1 - $0 }))")
            }.font(.headline.monospacedDigit())
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    (rate == nil ? Color.secondary.opacity(0.14) : .white)
                    if let rate {
                        Color(white: 0.10).frame(width: proxy.size.width * CGFloat(min(1, max(0, rate))))
                    }
                }.clipShape(Capsule()).overlay(Capsule().stroke(.gray.opacity(0.5)))
            }.frame(height: 12)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))]) {
                metric("黑目差", ReviewStyle.score(root?.scoreLead))
                metric("访问数", root?.visits?.formatted() ?? "—")
                metric("访问 / 秒", store.visitsPerSecond.map { String(format: "%.1f", $0) } ?? "—")
            }
        }
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.monospacedDigit().bold())
        }.accessibilityElement(children: .combine)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                if store.isAnalyzing || store.isAnalyzingAll {
                    Button(store.isAnalyzingAll ? "暂停" : "停止") { store.stopAnalysis() }.buttonStyle(.bordered)
                } else {
                    Button("分析此手") { store.requestAnalysis() }.buttonStyle(.borderedProminent)
                }
                if !store.isAnalyzingAll {
                    Button(store.canResumeAll ? "继续整盘" : "整盘分析") { store.analyzeAll() }.buttonStyle(.bordered)
                }
            }.font(.subheadline).disabled(!store.isEngineReady)
            if store.requestedTurns > 0 {
                ProgressView(value: Double(store.completedTurns), total: Double(store.requestedTurns)) {
                    Text("当前分支 · \(store.completedTurns) / \(store.requestedTurns)").font(.caption)
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private var mistakes: some View {
        let items = store.blunders
        return VStack(alignment: .leading, spacing: 8) {
            Text("损失 ≥ \(store.blunderThreshold, specifier: "%.1f") 目或胜率下降 ≥ \(store.winrateThreshold, specifier: "%.0f") 个百分点")
                .font(.caption).foregroundStyle(.secondary)
            if items.isEmpty {
                Text("已分析的相邻手中暂无恶手").font(.subheadline)
            } else {
                Text("点按回到落子前，对照实战与候选手").font(.caption)
                ForEach(items) { item in
                    Divider()
                    Button {
                        guard let parent = item.node.parent else { return }
                        store.jump(to: parent)
                        comparison = item.node
                        tab = .candidates
                        if store.isEngineReady && store.candidates.isEmpty { store.requestAnalysis() }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("第 \(item.turn) 手 · \(ReviewStyle.move(item.node.move, size: store.boardSize))").bold()
                            Text("损失 \(item.scoreLoss, specifier: "%.1f") 目 · 胜率降 \(item.winrateLoss, specifier: "%.1f") 个百分点")
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private extension View {
    func reviewCard() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct TrendView: View {
    @ObservedObject var store: GameStore
    @State private var score = false

    var body: some View {
        let points = store.winratePoints
        let last = max(1, store.totalTurns)
        let turn = store.currentTurn
        let bound = max(5, points.compactMap(\.score).map { abs($0) }.max() ?? 0).rounded(.up)
        VStack(alignment: .leading, spacing: 6) {
            Picker("走势", selection: $score) {
                Text("黑胜率").tag(false)
                Text("黑目差").tag(true)
            }.pickerStyle(.segmented)
            HStack(spacing: 4) {
                VStack(alignment: .trailing) {
                    Text(score ? "+\(Int(bound))" : "100%")
                    Spacer()
                    Text(score ? "0" : "50%")
                    Spacer()
                    Text(score ? "−\(Int(bound))" : "0%")
                }.font(.caption2).foregroundStyle(.secondary)
                GeometryReader { geo in
                    Canvas { c, size in
                        plot(c, size, points, last: last, turn: turn, bound: bound)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let fraction = min(1, max(0, value.location.x / max(1, geo.size.width)))
                        let target = Int((fraction * CGFloat(last)).rounded())
                        if target != store.currentTurn { store.seek(target) }
                    })
                    .accessibilityLabel(score ? "黑目差走势" : "黑胜率走势")
                    .accessibilityValue("第 \(turn) 手")
                    .accessibilityAdjustableAction { direction in store.step(direction == .increment ? 1 : -1) }
                }
            }.frame(height: 106)
            Text(points.isEmpty ? "分析后显示走势" : "第 \(turn) 手 · 拖动跳转 · 空缺为未分析")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func plot(_ c: GraphicsContext, _ size: CGSize, _ points: [WinratePoint], last: Int, turn: Int, bound: Double) {
        func x(_ t: Int) -> CGFloat { CGFloat(t) * size.width / CGFloat(last) }
        let center = size.height / 2
        c.fill(Path(CGRect(x: 0, y: center, width: size.width, height: 1)), with: .color(.secondary.opacity(0.35)))
        var line = Path()
        var previous: Int?
        for point in points {
            let fraction: Double
            if score {
                guard let value = point.score else { continue }
                fraction = 0.5 + value / (2 * bound)
            } else { fraction = point.black }
            let p = CGPoint(x: x(point.turn), y: size.height * CGFloat(1 - fraction))
            if previous == point.turn - 1 { line.addLine(to: p) } else { line.move(to: p) }
            previous = point.turn
            let r: CGFloat = point.turn == turn ? 4 : 1.5
            c.fill(Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: r*2, height: r*2)), with: .color(.accentColor))
        }
        c.stroke(line, with: .color(.accentColor), lineWidth: 1.8)
        c.fill(Path(CGRect(x: x(turn)-0.75, y: 0, width: 1.5, height: size.height)), with: .color(.orange))
    }
}

private struct VariationView: View {
    @ObservedObject var store: GameStore
    @State private var deletion: GameNode?
    @State private var promoting: GameNode?

    var body: some View {
        let current = store.currentNode
        VStack(alignment: .leading, spacing: 10) {
            Text("第 \(store.currentTurn) 手 · \(ReviewStyle.move(current.move, size: store.boardSize))").font(.headline)
            TextField("添加本手注释", text: Binding(get: { current.comment }, set: { text in
                if current === store.currentNode { store.setComment(text) }
            }), axis: .vertical).lineLimit(2...6).textFieldStyle(.roundedBorder).id(current.id)
            if current.parent != nil {
                HStack {
                    Button("升为主线") { promoting = current }
                    Spacer()
                    Button("删除此分支", role: .destructive) { deletion = current }
                }.font(.subheadline).buttonStyle(.bordered)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { row in
                            nodeButton(row).id(row.id)
                        }
                    }
                }.frame(height: 300)
                .onChange(of: current.id, initial: true) { _, id in proxy.scrollTo(id, anchor: .center) }
            }
        }
        .alert("删除此手及其全部后续变化？", isPresented: showing($deletion), presenting: deletion) { node in
            Button("删除", role: .destructive) { store.delete(node) }
            Button("取消", role: .cancel) {}
        }
        .alert("将这条变化升为主线？", isPresented: showing($promoting), presenting: promoting) { node in
            Button("升为主线") { store.promote(node) }
            Button("取消", role: .cancel) {}
        }
    }

    private func showing(_ node: Binding<GameNode?>) -> Binding<Bool> {
        Binding(get: { node.wrappedValue != nil }, set: { if !$0 { node.wrappedValue = nil } })
    }

    private struct Row: Identifiable {
        let node: GameNode
        let indent: Int
        let variation: Int
        let turn: Int
        var id: UUID { node.id }
    }

    private var rows: [Row] {
        var result = [Row]()
        var stack = [Row(node: store.tree.root, indent: 0, variation: 0, turn: 0)]
        while let row = stack.popLast() {
            result.append(row)
            for (index, child) in row.node.children.enumerated().reversed() {
                let indent = row.indent + (index == 0 ? 0 : 1)
                stack.append(Row(node: child, indent: indent, variation: index, turn: row.turn + (child.move == nil ? 0 : 1)))
            }
        }
        return result
    }

    private func nodeButton(_ row: Row) -> some View {
        Button { store.jump(to: row.node) } label: {
            HStack(spacing: 6) {
                if row.variation > 0 { Text("↳ 变化 \(row.variation)").foregroundStyle(.tint) }
                Text("\(row.turn)").monospacedDigit().foregroundStyle(.secondary)
                Text(row.node.move == nil && row.node.parent != nil ? "注释" : ReviewStyle.move(row.node.move, size: store.boardSize))
                if !row.node.comment.isEmpty { Image(systemName: "text.bubble") }
                Spacer(minLength: 0)
                if row.node.children.count > 1 { Text("\(row.node.children.count) 分支").font(.caption) }
            }.font(.subheadline).padding(.leading, CGFloat(min(5, row.indent)) * 10 + 6)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .background(row.node === store.currentNode ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

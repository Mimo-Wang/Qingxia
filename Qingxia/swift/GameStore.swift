import Foundation
import UIKit
import Combine

enum HeatmapMode: String, CaseIterable, Identifiable {
    case none, ownership, policy
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "关闭"
        case .ownership: return "领地"
        case .policy: return "策略"
        }
    }
}

@MainActor
final class GameStore: ObservableObject {
    let library = SGFLibrary()
    @Published private(set) var tree = GameTree()
    @Published private(set) var position = GoPosition(size: 19)
    @Published private(set) var moves: [GoMove] = []
    @Published private(set) var selectedCandidate: MoveInfo?
    @Published private(set) var pendingMove: GoMove?
    @Published private(set) var pendingResponse: AnalysisResponse?
    @Published private(set) var currentResponse: AnalysisResponse?
    @Published private var roots: [UUID: RootInfo] = [:]
    @Published var showSettings = false
    @Published var showSGFImporter = false
    @Published var boardSize = 19 {
        didSet {
            guard !loading, oldValue != boardSize else { return }
            resetGame()
            if tree.size != boardSize { boardSize = tree.size }
        }
    }
    @Published var komi = 7.5 {
        didSet {
            guard !loading, oldValue != komi else { return }
            tree.komi = komi
            gameRulesChanged()
        }
    }
    @Published var rules = "chinese" {
        didSet {
            guard !loading, oldValue != rules else { return }
            tree.rules = rules
            gameRulesChanged()
        }
    }
    @Published var visitsPerMove = 300 { didSet { settingsChanged() } }
    @Published var heatmap: HeatmapMode = .none { didSet { settingsChanged() } }
    @Published var reviewMode = true { didSet { cancelMove() } }
    @Published var liveAnalysis = true {
        didSet {
            if liveAnalysis { paused = false }
            settingsChanged()
        }
    }
    @Published var pvLength = 20 { didSet { settingsChanged() } }
    @Published var reportInterval = 0.3 { didSet { settingsChanged() } }
    @Published var blunderThreshold = 3.0
    @Published var winrateThreshold = 10.0
    @Published private(set) var logs: [String] = []
    @Published private(set) var isEngineReady = false
    @Published private(set) var engineStarting = false
    @Published private(set) var engineError: String?
    @Published private(set) var statusText = "等待引擎"
    @Published private(set) var isAnalyzing = false
    @Published private(set) var isAnalyzingAll = false
    @Published private(set) var completedTurns = 0
    @Published private(set) var requestedTurns = 0
    @Published private(set) var reducedBudget = false

    @Published private(set) var visitsPerSecond: Double?
    private var searchStart = ProcessInfo.processInfo.systemUptime
    private var loading = false
    private var engine: KataGoEngine?
    private var observers = Set<AnyCancellable>()
    private var engineObservers = Set<AnyCancellable>()
    private var startupTimer: Task<Void, Never>?
    private var silenceTimer: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var revision = UUID()
    private var request: ReviewRequest?
    private var trial = false
    private var paused = false
    private var background = false
    private var overheated = false
    private var needsRestart = false
    private var batchIDs: [UUID] = []
    private var batchDone = Set<Int>()
    private var preferred: [UUID: UUID] = [:]

    var currentNode: GameNode { tree.current }
    var nextColor: Stone { tree.nextPlayer }
    var currentTurn: Int { moves.count }
    var candidates: [MoveInfo] { currentResponse?.moveInfos ?? [] }
    var ownership: [Double]? { currentResponse?.ownership }
    var policy: [Double]? { currentResponse?.policy }
    var currentRoot: RootInfo? { currentResponse?.rootInfo ?? roots[positionNode.id] }
    private var positionNode: GameNode { currentNode.path.last(where: { $0.move != nil }) ?? tree.root }

    // Remember the chosen variation while scrubbing back through shared ancestors.
    var line: [GameNode] {
        var path = currentNode.path
        while let last = path.last, let child = last.children.first(where: { $0.id == preferred[last.id] }) ?? last.children.first {
            path.append(child)
        }
        return path
    }
    private var turnNodes: [GameNode] { line.filter { $0 === tree.root || $0.move != nil } }
    var totalTurns: Int { turnNodes.count - 1 }
    var analysisByTurn: [Int: RootInfo] {
        var result = [Int: RootInfo]()
        for (turn, node) in turnNodes.enumerated() { result[turn] = roots[node.id] }
        return result
    }
    var winratePoints: [WinratePoint] {
        turnNodes.enumerated().compactMap { turn, node in
            guard let root = roots[node.id], let rate = root.winrate else { return nil }
            return WinratePoint(turn: turn, black: rate, score: root.scoreLead, node: node)
        }
    }
    var blunders: [Blunder] {
        let path = turnNodes
        return path.indices.dropFirst().compactMap { turn in
            guard let before = roots[path[turn - 1].id], let after = roots[path[turn].id] else { return nil }
            return Blunder(node: path[turn], turn: turn, before: before, after: after,
                           scoreThreshold: blunderThreshold, winrateThreshold: winrateThreshold)
        }
    }
    var pvMoves: [GoMove] {
        guard let selectedCandidate else { return [] }
        var result = [GoMove]()
        var color = nextColor
        for text in (selectedCandidate.pv ?? [selectedCandidate.move]).prefix(max(1, pvLength)) {
            guard let move = decode(text, color: color) else { break }
            result.append(move)
            color = color.opponent
        }
        return result
    }
    private func decode(_ text: String, color: Stone) -> GoMove? {
        if text.lowercased() == "pass" { return .pass(color) }
        guard let point = GoCoords.parseKataGo(text, size: boardSize) else { return nil }
        return GoMove(color: color, x: point.x, y: point.y, isPass: false)
    }

    // MARK: - Tree editing
    func newGame(_ game: GameTree) {
        guard library.detach() else { return }
        load(game)
    }
    func resetGame() { newGame(GameTree(size: boardSize, komi: komi, rules: rules)) }
    func load(_ game: GameTree) {
        loading = true
        tree = game
        boardSize = game.size
        rules = game.rules
        komi = game.komi
        loading = false
        preferred.removeAll()
        clearResults()
        refreshPosition(edited: false)
    }
    func exportSGF() -> String { SGF.encode(tree) }
    func setComment(_ text: String) {
        guard text != currentNode.comment else { return }
        objectWillChange.send()
        currentNode.comment = text
        library.autosave(tree)
    }
    func jump(to node: GameNode) {
        guard node !== currentNode, tree.node(id: node.id) === node else { return }
        tree.current = node
        refreshPosition(edited: false)
    }
    func seek(_ turn: Int) {
        let path = turnNodes
        jump(to: path[min(max(0, turn), path.count - 1)])
    }
    func step(_ delta: Int) { seek(currentTurn + delta) }
    func undo() { if let parent = currentNode.parent { jump(to: parent) } }
    func promote(_ node: GameNode) {
        guard tree.promote(node) else { return }
        preferred.removeAll()
        refreshPosition(edited: true)
    }
    func delete(_ node: GameNode) {
        guard tree.delete(node) else { return }
        var stack = [node]
        while let removed = stack.popLast() {
            roots.removeValue(forKey: removed.id)
            preferred.removeValue(forKey: removed.id)
            stack.append(contentsOf: removed.children)
        }
        refreshPosition(edited: true)
    }
    func play(x: Int, y: Int) { commit(GoMove(color: nextColor, x: x, y: y, isPass: false)) }
    func pass() { commit(.pass(nextColor)) }
    private func commit(_ move: GoMove) {
        guard tree.play(move) else { statusText = "此处不能落子"; return }
        refreshPosition(edited: true)
    }
    func tap(x: Int, y: Int) {
        let move = GoMove(color: nextColor, x: x, y: y, isPass: false)
        if !reviewMode || move == pendingMove { commit(move); return }
        var preview = position
        cancelMove()
        guard preview.play(move) else { statusText = "此处不能落子"; return }
        pendingMove = move
        selectedCandidate = candidates.first { decode($0.move, color: nextColor) == move }
    }
    func confirmMove() { if let move = pendingMove { commit(move) } }
    func cancelMove() {
        if trial { cancelSearch() }
        pendingMove = nil
        pendingResponse = nil
        selectedCandidate = nil
    }
    func select(_ candidate: MoveInfo?) {
        cancelMove()
        selectedCandidate = candidate
    }
    func playSelected() {
        if let selectedCandidate, let move = decode(selectedCandidate.move, color: nextColor) { commit(move) }
    }
    func addPV() {
        let variation = pvMoves
        var check = position
        guard !variation.isEmpty else { return }
        for move in variation where !check.play(move) { statusText = "变化含非法着手"; return }
        for move in variation { if !tree.play(move) { break } }
        refreshPosition(edited: true)
    }
    private func refreshPosition(edited: Bool) {
        cancelSearch()
        for node in currentNode.path { if let parent = node.parent { preferred[parent.id] = node.id } }
        position = tree.position
        moves = tree.moves
        currentResponse = nil
        cancelMove()
        if !batchIDs.isEmpty && batchIDs != turnNodes.map(\.id) { resetBatch() }
        if edited { library.autosave(tree) }
        scheduleLive()
    }
    private func gameRulesChanged() {
        clearResults()
        refreshPosition(edited: true)
    }
    private func clearResults() {
        roots.removeAll()
        currentResponse = nil
        cancelMove()
        resetBatch()
    }
    private func settingsChanged() {
        cancelSearch()
        pendingResponse = nil
        scheduleLive()
    }
    func setError(_ message: String) { engineError = message }
}

// MARK: - One in-flight engine request, with resumable whole-line batches
extension GameStore {
    var canResumeAll: Bool { !isAnalyzingAll && requestedTurns > completedTurns }
    private var available: Bool { isEngineReady && !overheated && !background }
    private func resetBatch() {
        batchIDs.removeAll()
        batchDone.removeAll()
        requestedTurns = 0
        completedTurns = 0
    }
    private func cancelSearch() {
        revision = UUID()
        debounce?.cancel()
        silenceTimer?.cancel()
        if request != nil { engine?.terminateAll() }
        request = nil
        trial = false
        if isAnalyzing { statusText = "已暂停" }
        isAnalyzing = false
        isAnalyzingAll = false
        visitsPerSecond = nil
    }
    func stopAnalysis() {
        paused = true
        cancelSearch()
        statusText = "已暂停"
    }
    private func scheduleLive() {
        guard liveAnalysis, available, !paused else { return }
        let token = revision
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled, let self, self.revision == token else { return }
            self.requestAnalysis()
        }
    }
    func requestAnalysis() { analyzePosition(trialMove: nil) }
    func analyzePending() {
        guard let pendingMove else { return }
        analyzePosition(trialMove: pendingMove)
    }
    private func analyzePosition(trialMove: GoMove?) {
        guard available else { return }
        cancelSearch()
        paused = false
        var sequence = moves
        if let trialMove {
            sequence.append(trialMove)
            trial = true
            pendingResponse = nil
        } else {
            currentResponse = nil
        }
        submit(sequence, nodes: [sequence.count: positionNode.id])
    }
    func analyzeAll() {
        guard available else { return }
        cancelSearch()
        paused = false
        let ids = turnNodes.map(\.id)
        if batchIDs != ids || completedTurns == requestedTurns {
            resetBatch()
            batchIDs = ids
            requestedTurns = ids.count
        }
        isAnalyzingAll = true
        nextSegment()
    }
    private func nextSegment() {
        let path = turnNodes
        guard available, isAnalyzingAll, path.map(\.id) == batchIDs else { cancelSearch(); return }
        let turns = batchIDs.indices.filter { !batchDone.contains($0) }.prefix(12)
        guard let end = turns.last else {
            isAnalyzingAll = false
            isAnalyzing = false
            statusText = "整盘分析完成"
            return
        }
        let nodes = Dictionary(uniqueKeysWithValues: turns.map { ($0, batchIDs[$0]) })
        submit(path.prefix(end + 1).compactMap(\.move), nodes: nodes)
    }
    private var engineRules: String {
        let key = rules.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "中国", "中国规则", "cn", "chinese": return "chinese"
        case "日本", "日本规则", "jp", "japanese": return "japanese"
        case "韩国", "韩国规则", "kr", "korean": return "korean"
        case "nz", "new zealand": return "new-zealand"
        case "aga", "tromp-taylor": return key
        default: return rules
        }
    }
    private func submit(_ sequence: [GoMove], nodes: [Int: UUID]) {
        guard let engine, available else { return }
        let payload = sequence.map { move in
            [move.color == .black ? "B" : "W", move.isPass ? "pass" : GoCoords.kataGo(x: move.x, y: move.y, size: boardSize)]
        }
        var setup = [[String]]()
        for (color, points) in [("B", tree.setupBlack), ("W", tree.setupWhite)] {
            for point in points {
                if let (x, y) = GoCoords.parseSGF(point, size: boardSize) {
                    setup.append([color, GoCoords.kataGo(x: x, y: y, size: boardSize)])
                }
            }
        }
        let limit = max(1, visitsPerMove / (reducedBudget ? 2 : 1))
        let id = engine.analyze(
            moves: payload, initialStones: setup, boardSize: boardSize, komi: komi, rules: engineRules,
            maxVisits: limit, includeOwnership: !isAnalyzingAll && heatmap == .ownership,
            includePolicy: !isAnalyzingAll && heatmap == .policy, turns: nodes.keys.sorted(),
            initialPlayer: tree.initialPlayer == .black ? "B" : "W", pvLength: max(1, pvLength),
            reportInterval: min(5, max(0.1, reportInterval)))
        request = ReviewRequest(id: id, nodes: nodes, all: isAnalyzingAll)
        searchStart = ProcessInfo.processInfo.systemUptime
        visitsPerSecond = nil
        engineError = nil
        statusText = trial ? "选点试算中" : (isAnalyzingAll ? "整盘分析中" : "分析中")
        isAnalyzing = true
        armSilenceTimer(id: id)
    }
    private func armSilenceTimer(id: String) {
        silenceTimer?.cancel()
        let token = revision
        silenceTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self, token == self.revision, self.request?.id == id else { return }
            self.searchFailed("分析超过 15 秒无进展，请重试")
        }
    }
    private func searchFailed(_ message: String) {
        stopAnalysis()
        statusText = message
        engineError = message
    }
    private func apply(_ response: AnalysisResponse) {
        guard var active = request, active.id == response.id else { return }
        if let error = response.error, !error.isEmpty { searchFailed(error); return }
        guard let turn = response.turnNumber, active.nodes[turn] != nil, !active.completed.contains(turn) else { return }
        if response.noResults == true { searchFailed("分析未返回结果，请重试"); return }
        guard let root = response.rootInfo else { return }
        let final = response.isDuringSearch != true
        guard let node = active.accept(id: response.id, turn: turn, final: final) else { return }
        request = active
        if trial {
            pendingResponse = response
        } else {
            if final { roots[node] = root }
            if node == positionNode.id {
                currentResponse = response
                if let move = selectedCandidate?.move { selectedCandidate = candidates.first { $0.move == move } }
            }
        }
        if active.all && final {
            batchDone.insert(turn)
            completedTurns = batchDone.count
        }
        if let visits = root.visits, !active.all {
            let dt = ProcessInfo.processInfo.systemUptime - searchStart
            if dt > 0 { visitsPerSecond = Double(visits) / dt }
        }
        guard active.finished else { armSilenceTimer(id: active.id); return }
        silenceTimer?.cancel()
        request = nil
        if active.all { nextSegment(); return }
        statusText = trial ? "试算完成" : "分析完成"
        trial = false
        isAnalyzing = false
    }
}

// MARK: - Engine and resource pressure
extension GameStore {
    func bootstrap() {
        guard observers.isEmpty else { return }
        background = UIApplication.shared.applicationState == .background
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification,
                     UIApplication.didReceiveMemoryWarningNotification, ProcessInfo.thermalStateDidChangeNotification,
                     Notification.Name.NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] notice in self?.handleNotification(notice.name) }.store(in: &observers)
        }
        updateBudget()
        let manager = ModelManager.shared
        manager.$modelURL.compactMap { $0 }.sink { [weak self] url in
            self?.startEngine(url)
        }.store(in: &observers)
        manager.$errorMessage.compactMap { $0 }.sink { [weak self] error in
            guard let self, self.engine == nil else { return }
            self.engineError = error
            self.statusText = error
            self.engineStarting = false
        }.store(in: &observers)
        if manager.modelURL == nil {
            statusText = "准备模型"
            manager.refresh()
        }
    }
    private func handleNotification(_ name: Notification.Name) {
        switch name {
        case UIApplication.didEnterBackgroundNotification:
            background = true
            if isAnalyzingAll || trial { paused = true }
            cancelSearch()
        case UIApplication.didBecomeActiveNotification:
            guard background else { return }
            background = false
            updateBudget()
            if engine == nil, !paused, let url = ModelManager.shared.modelURL { startEngine(url) }
            else { scheduleLive() }
        case UIApplication.didReceiveMemoryWarningNotification:
            releaseResources("内存不足，已释放引擎和分析缓存，请重试")
        default: updateBudget()
        }
    }
    private func updateBudget() {
        let info = ProcessInfo.processInfo
        let old = reducedBudget
        let state = info.thermalState
        reducedBudget = info.isLowPowerModeEnabled || state == .serious || state == .critical
        overheated = state == .critical
        if overheated {
            releaseResources("设备过热，已暂停并清理缓存，请降温后重试")
        } else if !old && reducedBudget && isAnalyzing {
            if isAnalyzingAll { analyzeAll() }
            else if trial { analyzePending() }
            else { requestAnalysis() }
        }
    }
    private func releaseResources(_ message: String) {
        needsRestart = true
        paused = true
        stopEngine()
        logs = []
        clearResults()
        engineError = message
        statusText = message
    }
    func retryEngine() {
        guard !background, !overheated else { return }
        paused = false
        needsRestart = false
        if observers.isEmpty { bootstrap(); return }
        engineError = nil
        if let url = ModelManager.shared.modelURL { startEngine(url) }
        else { ModelManager.shared.refresh() }
    }
    private func startEngine(_ url: URL) {
        stopEngine()
        clearResults()
        guard !background, !overheated, !needsRestart else { return }
        guard let cfg = Bundle.main.url(forResource: "analysis_ipad", withExtension: "cfg") else {
            engineError = "缺少 analysis_ipad.cfg"
            statusText = "配置缺失"
            return
        }
        engineStarting = true
        engineError = nil
        statusText = "等待引擎版本响应"
        let instance = KataGoEngine(configURL: cfg, modelURL: url, workingDirectory: .documentsDirectory)
        engine = instance
        instance.$recentLines.sink { [weak self] lines in self?.logs = Array(lines.suffix(80)) }
            .store(in: &engineObservers)
        instance.$currentResponse.compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self, weak instance] response in
                guard let self, let instance, self.engine === instance else { return }
                self.apply(response)
            }.store(in: &engineObservers)
        instance.$failure.compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self, weak instance] message in
                guard let self, let instance, self.engine === instance else { return }
                self.stopEngine()
                self.engineError = message
                self.statusText = message
            }.store(in: &engineObservers)
        instance.$isReady.filter { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self, weak instance] _ in
                guard let self, let instance, self.engine === instance, !self.isEngineReady else { return }
                self.startupTimer?.cancel()
                self.engineStarting = false
                self.isEngineReady = true
                self.statusText = "引擎就绪"
                self.scheduleLive()
            }.store(in: &engineObservers)
        instance.start()
        startupTimer = Task { [weak self, weak instance] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard !Task.isCancelled, let self, let instance, self.engine === instance, !self.isEngineReady else { return }
            self.stopEngine()
            self.statusText = "引擎启动超时，请重试"
            self.engineError = self.statusText
        }
    }
    private func stopEngine() {
        cancelSearch()
        startupTimer?.cancel()
        engineObservers.removeAll()
        engine?.stop()
        engine = nil
        isEngineReady = false
        engineStarting = false
    }
    func shutdown() {
        observers.removeAll()
        stopEngine()
    }
}


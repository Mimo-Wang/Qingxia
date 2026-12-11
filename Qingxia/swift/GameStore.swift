import Foundation
import SwiftUI
import Combine

enum HeatmapMode: String, CaseIterable, Identifiable {
    case none
    case ownership
    case policy

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "关闭"
        case .ownership: return "领地"
        case .policy: return "策略"
        }
    }
}

struct WinratePoint: Identifiable {
    let id: Int
    let turn: Int
    let black: Double
}

@MainActor
final class GameStore: ObservableObject {
    // MARK: - 设置
    @Published var boardSize: Int = 19 {
        didSet { resetGame() }
    }
    @Published var komi: Double = 7.5
    @Published var rules: String = "chinese"
    @Published var visitsPerMove: Int = 300
    @Published var heatmap: HeatmapMode = .none {
        didSet { requestAnalysis() }
    }

    // MARK: - 对局状态
    @Published private(set) var position = GoPosition(size: 19)
    @Published private(set) var moves: [GoMove] = []
    @Published private(set) var selectedCandidate: MoveInfo?

    // MARK: - 引擎状态
    @Published private(set) var currentResponse: AnalysisResponse?
    @Published private(set) var analysisByTurn: [Int: RootInfo] = [:]
    @Published private(set) var logs: [String] = []
    @Published private(set) var isEngineReady = false
    @Published private(set) var engineStarting = false
    @Published private(set) var engineError: String?
    @Published var showSettings = false
    @Published var showSGFImporter = false

    /// b10c128（v8，约 15MB）的下载地址；App 不内置模型，首次启动时取回并缓存到 Application Support。
    private static let modelRemoteURL = URL(string: "https://media.katagotraining.org/uploaded/networks/models/kata1/kata1-b10c128-s1141046784-d204142634.txt.gz")!

    private var engine: KataGoEngine?
    private var activeID: String?
    private var cancellables = Set<AnyCancellable>()
    private var startupTimeoutTask: Task<Void, Never>?

    nonisolated init() {}

    // MARK: - 派生数据

    var nextColor: Stone { moves.count % 2 == 0 ? .black : .white }

    var candidates: [MoveInfo] { currentResponse?.moveInfos ?? [] }

    var ownership: [Double]? { currentResponse?.ownership }

    var policy: [Double]? { currentResponse?.policy }

    var currentRoot: RootInfo? { currentResponse?.rootInfo }

    var currentTurn: Int { moves.count }

    var winratePoints: [WinratePoint] {
        analysisByTurn.keys
            .filter { $0 <= moves.count }
            .sorted()
            .compactMap { turn in
                guard let root = analysisByTurn[turn], let w = root.winrate else { return nil }
                let black = root.currentPlayer?.uppercased() == "W" ? 1 - w : w
                return WinratePoint(id: turn, turn: turn, black: black)
            }
    }

    var pvMoves: [GoMove] {
        guard let selectedCandidate, let pv = selectedCandidate.pv else { return [] }
        var result: [GoMove] = []
        var color = nextColor
        for coordinate in pv {
            if let point = GoCoords.parseKataGo(coordinate, size: boardSize) {
                result.append(GoMove(color: color, x: point.x, y: point.y, isPass: false))
            }
            color = color.opponent
        }
        return result
    }

    // MARK: - 生命周期

    func bootstrap() {
        guard engine == nil else { return }
        engineStarting = true
        engineError = nil
        BootLog.write("bootstrap 开始")
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Qingxia", isDirectory: true)
            try? fm.createDirectory(at: support, withIntermediateDirectories: true)
            // KataGo 的日志目录写成相对路径（logDir = katago_logs），因此把引擎的
            // 工作目录设在 Documents：崩溃后用户可以在「文件」App 里直接取出
            // Documents/katago_logs/*.log，其中包含引擎启动全过程和 FATAL ERROR 文本。
            let engineWorkingDir = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]

            let configURL = support.appendingPathComponent("analysis_ipad.cfg")
            let modelURL = support.appendingPathComponent("model.txt.gz")
            BootLog.write("复制资源文件")
            // 配置每次强制覆盖：旧版沙箱里可能残留 Metal/CoreML 配置，
            // 而新二进制已改用 Eigen CPU 后端，必须让新配置生效。
            if let cfgSource = Bundle.main.url(forResource: "analysis_ipad", withExtension: "cfg") {
                try? FileManager.default.removeItem(at: configURL)
                try? FileManager.default.copyItem(at: cfgSource, to: configURL)
            }
            // 模型约 15MB（b10c128）：优先用 App 内置的；没有就首次启动时下载。
            if !fm.fileExists(atPath: modelURL.path) {
                if let bundled = Bundle.main.url(forResource: "model", withExtension: "txt.gz") {
                    try? fm.copyItem(at: bundled, to: modelURL)
                } else {
                    await Self.downloadModelIfNeeded(to: modelURL)
                }
            }

            let missingConfig = !fm.fileExists(atPath: configURL.path)
            let missingModel = !fm.fileExists(atPath: modelURL.path)
            BootLog.write("资源检查完成 cfg缺失=\(missingConfig) model缺失=\(missingModel)")

            await MainActor.run {
                if missingConfig || missingModel {
                    self.engineError = "缺少模型或配置文件：\(missingConfig ? "cfg " : "")\(missingModel ? "model" : "")"
                    self.engineStarting = false
                    BootLog.write("资源缺失，中止启动")
                    return
                }
                BootLog.write("创建 KataGoEngine")
                let engine = KataGoEngine(
                    configURL: configURL,
                    modelURL: modelURL,
                    workingDirectory: engineWorkingDir
                )
                self.engine = engine

                engine.$currentResponse
                    .compactMap { $0 }
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] response in
                        Task { @MainActor in self?.apply(response) }
                    }
                    .store(in: &self.cancellables)

                engine.$recentLines
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] lines in
                        Task { @MainActor in self?.logs = Array(lines.suffix(80)) }
                    }
                    .store(in: &self.cancellables)

                // 不再在 start() 返回后就把 UI 标成「就绪」：KataGo 要等配置解析、
                // 模型加载、NN server 线程全部起来才真正可用。以引擎自己上报为准。
                engine.$isReady
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] ready in
                        guard let self, ready else { return }
                        Task { @MainActor in self.engineDidBecomeReady() }
                    }
                    .store(in: &self.cancellables)

                BootLog.write("engine.start() 调用前")
                engine.start()
                BootLog.write("engine.start() 返回，等待 query_version")
                self.startStartupTimeout()
            }
        }
    }

    /// 下载模型到指定路径；失败只记日志，由后面的「缺少模型」检查给出用户可见错误。
    private nonisolated static func downloadModelIfNeeded(to destination: URL) async {
        BootLog.write("模型缺失，开始下载 b10c128（约 15MB）")
        do {
            let (tmpURL, response) = try await URLSession.shared.download(from: modelRemoteURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                BootLog.write("模型下载失败：HTTP \(http.statusCode)")
                return
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tmpURL, to: destination)
            let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
            BootLog.write("模型下载完成（\(size / 1024 / 1024) MB）")
        } catch {
            BootLog.write("模型下载失败：\(error.localizedDescription)")
        }
    }

    private func engineDidBecomeReady() {
        startupTimeoutTask?.cancel()
        startupTimeoutTask = nil
        guard !isEngineReady else { return }
        isEngineReady = true
        engineStarting = false
        engineError = nil
        BootLog.write("引擎就绪，发起首次分析")
        requestAnalysis()
    }

    /// 启动超时只影响 UI 提示，不会杀掉引擎；用于把「永远转圈」变成一条可读错误。
    private func startStartupTimeout() {
        startupTimeoutTask?.cancel()
        startupTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard !self.isEngineReady else { return }
            self.engineStarting = false
            self.engineError = "引擎 120 秒内未就绪：模型加载可能失败或进程被系统终止，请查看诊断页的引擎日志与早期探针。"
            BootLog.write("引擎启动超时（120s）")
        }
    }

    // MARK: - 落子与分析

    func play(x: Int, y: Int) {
        let move = GoMove(color: nextColor, x: x, y: y, isPass: false)
        guard position.play(move) else { return }
        moves.append(move)
        selectedCandidate = nil
        requestAnalysis()
    }

    func pass() {
        let move = GoMove.pass(nextColor)
        guard position.play(move) else { return }
        moves.append(move)
        selectedCandidate = nil
        requestAnalysis()
    }

    func undo() {
        guard !moves.isEmpty else { return }
        moves.removeLast()
        rebuildPosition()
        selectedCandidate = nil
        requestAnalysis()
    }

    func resetGame() {
        position = GoPosition(size: boardSize)
        moves = []
        analysisByTurn = [:]
        currentResponse = nil
        selectedCandidate = nil
        requestAnalysis()
    }

    func analyzeAll() {
        guard let engine else { return }
        engine.terminateAll()
        let turns = Array(0...moves.count)
        activeID = engine.analyze(
            moves: movesPayload(),
            boardSize: boardSize,
            komi: komi,
            rules: rules,
            maxVisits: min(visitsPerMove, 100),
            includeOwnership: false,
            includePolicy: false,
            turns: turns
        )
    }

    func requestAnalysis() {
        guard let engine else { return }
        engine.terminateAll()
        activeID = engine.analyze(
            moves: movesPayload(),
            boardSize: boardSize,
            komi: komi,
            rules: rules,
            maxVisits: visitsPerMove,
            includeOwnership: heatmap != .none,
            includePolicy: heatmap == .policy
        )
    }

    func select(_ candidate: MoveInfo?) {
        selectedCandidate = candidate
    }

    func setError(_ message: String) {
        engineError = message
    }

    func shutdown() {
        startupTimeoutTask?.cancel()
        startupTimeoutTask = nil
        engine?.stop()
    }

    // MARK: - SGF

    func importSGF(at url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            engineError = "无法读取 SGF 文件"
            return
        }
        let game = SGF.parse(text)
        boardSize = game.size
        komi = game.komi
        rules = game.rules

        var start = GoPosition(size: game.size)
        for coordinate in game.setupBlack {
            if let point = GoCoords.parseSGF(coordinate, size: game.size) {
                start.playOrIgnore(GoMove(color: .black, x: point.x, y: point.y, isPass: false))
            }
        }
        for coordinate in game.setupWhite {
            if let point = GoCoords.parseSGF(coordinate, size: game.size) {
                start.playOrIgnore(GoMove(color: .white, x: point.x, y: point.y, isPass: false))
            }
        }
        var replayed: [GoMove] = []
        for move in game.moves {
            if start.play(move) { replayed.append(move) }
        }
        position = start
        moves = replayed
        analysisByTurn = [:]
        currentResponse = nil
        selectedCandidate = nil
        requestAnalysis()
    }

    func exportSGF() -> String {
        SGF.encode(
            size: boardSize,
            komi: komi,
            rules: rules,
            position: GoPosition(size: boardSize),
            moves: moves
        )
    }

    // MARK: - private

    private func movesPayload() -> [[String]] {
        moves.map { move in
            let color = move.color == .black ? "B" : "W"
            let coordinate = move.isPass ? "pass" : GoCoords.kataGo(x: move.x, y: move.y, size: boardSize)
            return [color, coordinate]
        }
    }

    private func rebuildPosition() {
        var rebuilt = GoPosition(size: boardSize)
        for move in moves { rebuilt.playOrIgnore(move) }
        position = rebuilt
    }

    private func apply(_ response: AnalysisResponse) {
        if let turn = response.turnNumber, let root = response.rootInfo {
            analysisByTurn[turn] = root
        }
        let isForCurrentTurn = response.turnNumber == nil || response.turnNumber == moves.count
        if response.id == activeID && isForCurrentTurn {
            currentResponse = response
        }
    }
}

private func copyResourceIfNeeded(from source: URL?, to destination: URL) {
    guard let source,
          !FileManager.default.fileExists(atPath: destination.path) else { return }
    try? FileManager.default.copyItem(at: source, to: destination)
}
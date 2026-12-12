import Foundation
import Combine
import os

struct RootInfo: Decodable {
    let winrate, scoreLead, scoreSelfplay: Double?
    let visits: Int64?
    let currentPlayer: String?
}

struct MoveInfo: Decodable {
    let move: String
    let order: Int?
    let visits: Int64?
    let winrate, lcb, scoreLead, scoreMean, prior: Double?
    let pv: [String]?
}

struct AnalysisResponse: Decodable {
    let id: String
    let turnNumber: Int?
    let isDuringSearch, noResults: Bool?
    let rootInfo: RootInfo?
    let moveInfos: [MoveInfo]?
    let ownership, policy: [Double]?
    let error: String?
}

// Native failures and errors emitted before parsing a query have no id.
private struct Envelope: Decodable {
    let id, action, version, error, warning: String?
}

private enum EngineEvent {
    case log(String), ready(String), failure(String), result(AnalysisResponse)

    static func decode(_ line: String) -> Self {
        if line.hasPrefix("STDERR ") {
            let message = String(line.dropFirst(7))
            return message.contains("FATAL ERROR") ? .failure(message) : .log(message)
        }
        let data = Data(line.utf8)
        let decoder = JSONDecoder()
        do {
            let frame = try decoder.decode(Envelope.self, from: data)
            if frame.action == "bridge_exit" { return .failure("引擎意外退出") }
            guard let id = frame.id, !id.isEmpty else {
                return .failure(frame.error ?? "引擎响应缺少 ID")
            }
            if id == "version" {
                if let error = frame.error { return .failure(error) }
                guard frame.action == "query_version", let version = frame.version,
                      !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .failure("引擎版本握手失败")
                }
                return .ready(version)
            }
            if let warning = frame.warning, frame.error == nil { return .log(warning) }
            return .result(try decoder.decode(AnalysisResponse.self, from: data))
        } catch {
            return .failure("引擎响应解码失败：\(error) — \(line.prefix(120))")
        }
    }
}

@MainActor final class KataGoEngine: ObservableObject {
    @Published private(set) var currentResponse: AnalysisResponse?
    @Published private(set) var lastResponse: AnalysisResponse?
    @Published private(set) var recentLines: [String] = []
    @Published private(set) var isReady = false
    @Published private(set) var failure: String?

    // Every instance shares one lane: stopAndWait must finish before the next
    // bridge changes the process-wide C++ standard streams.
    private static let io = DispatchQueue(label: "qingxia.engine.io", qos: .userInitiated)
    private let decodeQueue = DispatchQueue(label: "qingxia.engine.decode", qos: .userInitiated)
    private let configURL, modelURL, workingDirectory: URL
    private var bridge: KataGoAnalysisBridgeObjC?
    private var generation = UUID()
    private var activeQueryID: String?
    private var counter = 0

    init(configURL: URL, modelURL: URL, workingDirectory: URL) {
        self.configURL = configURL
        self.modelURL = modelURL
        self.workingDirectory = workingDirectory
    }

    func start() {
        guard bridge == nil else { return }
        generation = UUID()
        let token = generation
        failure = nil
        recentLines = []
        let config = URL.applicationSupportDirectory.appending(path: "Qingxia/engine.cfg")
        let native = KataGoAnalysisBridgeObjC(configPath: config.path, modelPath: modelURL.path,
                                              workingDirectory: workingDirectory.path) { [weak self] line in
            self?.decodeQueue.async { [weak self] in
                let event = EngineEvent.decode(line)
                DispatchQueue.main.async { [weak self] in self?.receive(event, token: token) }
            }
        }
        bridge = native
        Self.io.async { [weak self, configURL] in
            do {
                let available = os_proc_available_memory() / 1_048_576
                let threads = available >= 1024 ? 4 : 2
                let template = try String(contentsOf: configURL, encoding: .utf8)
                let cfg = template.replacingOccurrences(of: "numEigenThreadsPerModel = 4", with: "numEigenThreadsPerModel = \(threads)")
                    .replacingOccurrences(of: "numSearchThreadsPerAnalysisThread = 4", with: "numSearchThreadsPerAnalysisThread = \(threads)")
                try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
                try cfg.write(to: config, atomically: true, encoding: .utf8)
                DispatchQueue.main.async { [weak self] in
                    self?.receive(.log("Eigen \(threads) 线程，可用内存 \(available) MiB"), token: token)
                }
                native.start()
                native.sendJSON(#"{"id":"version","action":"query_version"}"#)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.receive(.failure("配置加载失败：\(error.localizedDescription)"), token: token)
                }
            }
        }
    }

    func stop() {
        generation = UUID()
        if let native = bridge { Self.io.async { native.stopAndWait() } }
        bridge = nil
        activeQueryID = nil
        currentResponse = nil
        lastResponse = nil
        isReady = false
    }

    func analyze(moves: [[String]], initialStones: [[String]]? = nil, boardSize: Int = 19,
                 komi: Double = 7.5, rules: String = "chinese", maxVisits: Int = 300,
                 includeOwnership: Bool = false, includePolicy: Bool = false, turns: [Int]? = nil,
                 initialPlayer: String? = nil, pvLength: Int = 20, reportInterval: Double = 0.3) -> String {
        counter += 1
        let id = "q\(counter)"
        var query: [String: Any] = [
            "id": id, "moves": moves, "rules": rules, "komi": komi,
            "boardXSize": boardSize, "boardYSize": boardSize, "maxVisits": maxVisits,
            "includeOwnership": includeOwnership, "includePolicy": includePolicy,
            "reportDuringSearchEvery": reportInterval, "analysisPVLen": pvLength
        ]
        if let initialStones { query["initialStones"] = initialStones }
        if let initialPlayer { query["initialPlayer"] = initialPlayer }
        if let turns { query["analyzeTurns"] = turns }
        activeQueryID = id
        currentResponse = nil
        do {
            let line = String(decoding: try JSONSerialization.data(withJSONObject: query), as: UTF8.self)
            if let native = bridge, isReady { Self.io.async { native.sendJSON(line) } }
        } catch {
            receive(.failure(error.localizedDescription), token: generation)
        }
        return id
    }

    func terminateAll() {
        activeQueryID = nil
        if let native = bridge, isReady { Self.io.async { native.terminateAll() } }
    }

    private func receive(_ event: EngineEvent, token: UUID) {
        guard token == generation else { return }
        switch event {
        case .failure(let message):
            log("引擎错误：\(message)")
            stop()
            failure = message
        case .log(let message): log(message)
        case .ready(let version):
            guard !isReady else { return }
            log("KataGo \(version) 握手完成")
            isReady = true
        case .result(let result):
            lastResponse = result
            if let error = result.error { log(error) }
            if result.id == activeQueryID { currentResponse = result }
        }
    }

    private func log(_ text: String) {
        recentLines.append(text)
        if recentLines.count > 200 { recentLines.removeFirst() }
        BootLog.write("KataGo: \(text)")
    }
}

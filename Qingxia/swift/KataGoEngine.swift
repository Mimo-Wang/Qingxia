// KataGoEngine.swift
// 参考骨架：Swift 侧收发 analysis JSON，并把结果转成可订阅的状态。
// 前置条件：在 App 的 Bridging Header 中 #import "KataGoAnalysisBridgeObjC.h"

import Foundation
import Combine

// MARK: - 协议数据模型（字段名严格对齐 KataGo Analysis Engine）

struct RootInfo: Decodable {
    let winrate: Double?
    let scoreLead: Double?
    let scoreSelfplay: Double?
    let visits: Int64?
    let currentPlayer: String?
}

struct MoveInfo: Decodable {
    let move: String
    let order: Int?
    let visits: Int64?
    let winrate: Double?
    let lcb: Double?
    let scoreLead: Double?
    let scoreMean: Double?
    let prior: Double?
    let pv: [String]?
}

struct AnalysisResponse: Decodable {
    let id: String
    let turnNumber: Int?
    let isDuringSearch: Bool?
    let noResults: Bool?
    let rootInfo: RootInfo?
    let moveInfos: [MoveInfo]?
    let ownership: [Double]?
    let policy: [Double]?
    let error: String?
}

// MARK: - 引擎封装

final class KataGoEngine: ObservableObject {
    /// 最新一条属于当前 query 的分析结果（含搜索中的中间结果）。
    @Published private(set) var currentResponse: AnalysisResponse?
    /// 兼容旧代码：无论 id 是否匹配，保留最后一条解析成功的响应。
    @Published private(set) var lastResponse: AnalysisResponse?
    @Published private(set) var recentLines: [String] = []
    /// 引擎真正就绪（收到 query_version 回包，或日志出现 "Started, ready ..."）。
    @Published private(set) var isReady = false

    private var bridge: KataGoAnalysisBridgeObjC?
    private var counter = 0
    private var activeQueryID: String?
    private let queue = DispatchQueue(label: "com.example.qingxia.engine", qos: .userInitiated)

    init(configURL: URL, modelURL: URL, workingDirectory: URL) {
        let bridge = KataGoAnalysisBridgeObjC(
            configPath: configURL.path,
            modelPath: modelURL.path,
            workingDirectory: workingDirectory.path
        ) { [weak self] line in
            self?.handle(line: line)
        }
        self.bridge = bridge
    }

    func start() {
        bridge?.start()
        let query: [String: Any] = ["id": "version", "action": "query_version"]
        send(object: query)
    }

    func stop() {
        bridge?.stopAndWait()
    }

    /// 提交单局面分析；返回 id，结果按 (id, turnNumber) 匹配。
    func analyze(
        moves: [[String]],
        initialStones: [[String]]? = nil,
        boardSize: Int = 19,
        komi: Double = 7.5,
        rules: String = "chinese",
        maxVisits: Int = 300,
        includeOwnership: Bool = false,
        includePolicy: Bool = false,
        turns: [Int]? = nil
    ) -> String {
        counter += 1
        let id = "q\(counter)"
        var query: [String: Any] = [
            "id": id,
            "moves": moves,
            "rules": rules,
            "komi": komi,
            "boardXSize": boardSize,
            "boardYSize": boardSize,
            "maxVisits": maxVisits,
            "includeOwnership": includeOwnership,
            "includePolicy": includePolicy,
            "reportDuringSearchEvery": 0.3,
            "analysisPVLen": 10
        ]
        if let initialStones { query["initialStones"] = initialStones }
        if let turns { query["analyzeTurns"] = turns }
        activeQueryID = id
        send(object: query)
        return id
    }

    func terminateAll() {
        send(object: ["id": "terminate_all", "action": "terminate_all"])
    }

    private func send(object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        queue.async { [weak self] in
            self?.bridge?.sendJSON(line)
        }
    }

    private func handle(line: String) {
        if line.hasPrefix("STDERR ") {
            let text = String(line.dropFirst(7))
            appendLog(text)
            // 引擎日志同时落盘：进程被系统杀掉后，下次启动仍可在诊断页看到最后一步。
            BootLog.write("KataGo: \(text)")
            // KataGo 打印这一行时，模型与 NN server 线程都已就绪。
            if text.contains("Started, ready to begin handling requests") {
                markReady()
            }
            return
        }
        guard let data = line.data(using: .utf8) else { return }
        do {
            let response = try JSONDecoder().decode(AnalysisResponse.self, from: data)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // 把引擎回传的 FATAL ERROR / 异常文本显示在日志区，便于定位崩溃根因。
                if let err = response.error, !err.isEmpty {
                    self.appendLog("引擎错误: \(err)")
                    BootLog.write("引擎错误: \(err)")
                }
                self.lastResponse = response
                if response.id == self.activeQueryID {
                    self.currentResponse = response
                }
                // query_version 的回包是引擎完整启动（配置、模型、NN 线程全部就绪）的标志。
                if response.id == "version" {
                    self.markReady()
                }
            }
        } catch {
            appendLog("JSON decode failed: \(error.localizedDescription) — \(line.prefix(200))")
        }
    }

    /// 幂等：只在第一次就绪时更新，避免重复触发 GameStore 的首次分析。
    private func markReady() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isReady else { return }
            self.isReady = true
        }
    }

    private func appendLog(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.recentLines.append(text)
            if self?.recentLines.count ?? 0 > 200 {
                self?.recentLines.removeFirst()
            }
        }
    }
}
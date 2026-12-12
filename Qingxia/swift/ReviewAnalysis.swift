import Foundation

struct WinratePoint: Identifiable {
    let turn: Int
    let black: Double
    let score: Double?
    let node: GameNode
    var id: UUID { node.id }
}

struct Blunder: Identifiable {
    let node: GameNode
    let turn: Int
    let scoreLoss: Double
    let winrateLoss: Double
    let color: Stone
    var id: UUID { node.id }

    // reportAnalysisWinratesAs = BLACK. currentPlayer only describes whose turn it is.
    init?(node: GameNode, turn: Int, before: RootInfo, after: RootInfo,
          scoreThreshold: Double, winrateThreshold: Double) {
        guard let move = node.move else { return nil }
        let sign: Double = move.color == .black ? 1 : -1
        var score = 0.0, rate = 0.0
        if let a = before.scoreLead, let b = after.scoreLead { score = max(0, (a - b) * sign) }
        if let a = before.winrate, let b = after.winrate { rate = max(0, (a - b) * sign * 100) }
        guard (score > 0 && score >= scoreThreshold) || (rate > 0 && rate + 1e-9 >= winrateThreshold) else { return nil }
        self.node = node
        self.turn = turn
        self.scoreLoss = score
        self.winrateLoss = rate
        self.color = move.color
    }
}

/// Immutable turn→node mapping for one submitted path. Only final responses consume a turn.
struct ReviewRequest {
    let id: String
    let nodes: [Int: UUID]
    let all: Bool
    private(set) var completed = Set<Int>()

    init(id: String, nodes: [Int: UUID], all: Bool) {
        self.id = id
        self.nodes = nodes
        self.all = all
    }

    var finished: Bool { completed.count == nodes.count }

    mutating func accept(id: String, turn: Int?, final: Bool) -> UUID? {
        guard id == self.id, let turn, let node = nodes[turn], !completed.contains(turn) else { return nil }
        if final { completed.insert(turn) }
        return node
    }
}

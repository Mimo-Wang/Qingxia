import Foundation

// swiftc Qingxia/swift/{GoBoard,SGFTree,ReviewAnalysis}.swift Tests/ReviewTests.swift -o /tmp/review
// Mirror the values used by ReviewAnalysis without linking the ObjC++ bridge.
struct RootInfo {
    let winrate, scoreLead, scoreSelfplay: Double?
    let visits: Int64?
    let currentPlayer: String?
}

@main
struct ReviewTests {
    static func main() {
        let tree = GameTree(size: 9)
        precondition(tree.current === tree.root)
        precondition(tree.mainLine.count == 1)
        precondition(tree.play(GoMove(color: .black, x: 0, y: 0, isPass: false)) == true)
        precondition(tree.current.depth == 1)
        precondition(tree.mainLine.last?.move != nil)
        let before = RootInfo(winrate: 0.80, scoreLead: 5, scoreSelfplay: nil, visits: 100, currentPlayer: "B")
        let after = RootInfo(winrate: 0.68, scoreLead: 2, scoreSelfplay: nil, visits: 100, currentPlayer: "W")
        precondition(Blunder(node: tree.current, turn: 1, before: before, after: after,
                             scoreThreshold: 3, winrateThreshold: 10) != nil)
        let black = tree.current
        precondition(tree.play(.pass(.white)))
        let white = tree.current
        let whiteLoss = Blunder(node: white, turn: 2, before: after, after: before,
                                scoreThreshold: 3, winrateThreshold: 100)
        precondition(whiteLoss?.scoreLoss == 3)
        precondition(abs((whiteLoss?.winrateLoss ?? 0) - 12) < 1e-8)
        precondition(Blunder(node: white, turn: 2, before: before, after: after,
                             scoreThreshold: 3, winrateThreshold: 10) == nil)
        let threshold = RootInfo(winrate: 0.70, scoreLead: nil, scoreSelfplay: nil, visits: 20, currentPlayer: "W")
        precondition(Blunder(node: black, turn: 1, before: before, after: threshold,
                             scoreThreshold: 3, winrateThreshold: 10) != nil)
        precondition(Blunder(node: black, turn: 1, before: before, after: threshold,
                             scoreThreshold: 3, winrateThreshold: 11) == nil)
        tree.current = tree.root
        precondition(tree.play(.pass(.black)))
        let other = tree.current
        precondition(black.depth == other.depth && black.id != other.id)
        var query = ReviewRequest(id: "v2", nodes: [0: tree.root.id, 1: other.id], all: true)
        precondition(query.accept(id: "v1", turn: 1, final: true) == nil)
        precondition(query.accept(id: "v2", turn: nil, final: true) == nil)
        precondition(query.accept(id: "v2", turn: 2, final: true) == nil)
        precondition(query.accept(id: "v2", turn: 1, final: false) == other.id)
        precondition(query.completed.isEmpty)
        precondition(query.accept(id: "v2", turn: 1, final: true) == other.id)
        precondition(query.accept(id: "v2", turn: 1, final: false) == nil)
        precondition(query.accept(id: "v2", turn: 1, final: true) == nil)
        precondition(!query.finished)
        precondition(query.accept(id: "v2", turn: 0, final: true) == tree.root.id)
        precondition(query.finished)
        print("ReviewTests passed")
    }
}

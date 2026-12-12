// From repository root:
// swiftc Qingxia/swift/GoBoard.swift Qingxia/swift/SGFTree.swift Tests/Tree.swift -o /tmp/qx-tree && /tmp/qx-tree
import Foundation

@main
struct TreeRegression {
    static func main() throws {
        let input = #"(;FF[4]GM[1]SZ[9]KM[6.5]RU[Japanese]GN[试局]PB[黑]PW[白]XQ[a][b]C[根(;W[aa\])];B[aa]C[右\]反斜\\](;W[];B[bb](;W[cc]TR[cc])(;W[dd]))(;W[ee];C[注释];B[tt]))"#
        let tree = try SGF.parse(input)
        precondition(tree.title == "试局" && tree.blackName == "黑" && tree.whiteName == "白")
        precondition(tree.komi == 6.5 && tree.rules == "Japanese" && tree.size == 9)
        precondition(tree.root.comment == "根(;W[aa])" && tree.root.children.count == 1)
        precondition(tree.mainLine.map(\.depth) == [0, 1, 2, 3, 4])
        let first = tree.mainLine[1]
        precondition(first.comment == "右]反斜\\" && first.children.count == 2)
        precondition(first.children[0].move == GoMove.pass(.white))
        precondition(tree.mainLine[3].children.count == 2)
        let encoded = SGF.encode(tree)
        precondition(encoded.contains("XQ[a][b]") && encoded.contains("TR[cc]"))
        precondition(!encoded.contains("AB[") && encoded.contains(";B[]"))
        let decoded = try SGF.parse(encoded)
        precondition(SGF.encode(decoded) == encoded)
        precondition(!tree.back() && tree.forward() && tree.forward(1))
        let branch = tree.current
        precondition(tree.forward() && tree.current.depth == 2 && tree.nextPlayer == .black)
        precondition(tree.forward() && tree.moves.last == GoMove.pass(.black))
        precondition(tree.promote(tree.current) && tree.mainLine.last === tree.current)
        precondition(tree.delete(branch) && tree.current === first && tree.node(id: branch.id) == nil)
        precondition(!tree.delete(tree.root) && !tree.forward(1))
        precondition(tree.play(.pass(.white)) && first.children.count == 1)
        precondition(tree.back() && tree.play(GoMove(color: .white, x: 2, y: 4, isPass: false)))
        precondition(first.children.count == 2 && first.children[1] === tree.current)
        precondition(!tree.play(GoMove(color: .black, x: 0, y: 0, isPass: false)))

        let firstInRoot = try SGF.parse("(;SZ[9]HA[2]AB[cc][gg]W[ee]C[首手])")
        let split = SGF.encode(firstInRoot)
        precondition(split.contains("HA[2];W[ee]C[首手]") && firstInRoot.root.move == nil)
        let handicap = try SGF.parse("(;SZ[9]HA[2]AB[cc][gg];W[ee])")
        precondition(handicap.nextPlayer == .white && handicap.position.lastMove == nil)
        precondition(handicap.forward() && handicap.nextPlayer == .black)
        precondition(SGF.encode(handicap).contains("AB[cc][gg]"))
        let ko = try SGF.parse("(;SZ[9]PL[B]AB[ab][ba][cb]AW[bb][ac][cc][bd];B[bc])")
        precondition(ko.forward() && ko.position.captures[Stone.black.rawValue] == 1)
        precondition(ko.position.stone(x: 1, y: 1) == .empty)
        let recapture = GoMove(color: .white, x: 1, y: 1, isPass: false)
        precondition(!ko.play(recapture) && ko.play(.pass(.white)) && ko.play(.pass(.black)))
        precondition(ko.play(recapture) && ko.position.captures[Stone.white.rawValue] == 1)
        let replay = try SGF.parse(SGF.encode(ko))
        precondition(replay.mainLine.last?.position.stones == ko.position.stones)
        let range = try SGF.parse("(;SZ[9]AB[aa:bb]PL[B]C[一\\\r\n二])")
        precondition(range.setupBlack.count == 4 && range.nextPlayer == .black && range.root.comment == "一二")

        for bad in ["", "(;SZ[999])", "(;KM[nan])", "(;B[a1])", "(;SZ[9];W[jj])", "(;C[broken)",
                    "(;AB[aa]AW[aa])", "(;B[aa];W[aa])", "(;B[aa]W[bb])", "(;B[aa]() )", "(;)(;)",
                    "(;B[aa](;W[bb]);B[cc])", "(" + String(repeating: ";", count: 20001) + ")"] {
            do {
                _ = try SGF.parse(bad)
                preconditionFailure("Accepted invalid SGF: \(bad.prefix(64))")
            } catch { precondition(!error.localizedDescription.isEmpty) }
        }
        print("Tree regression passed")
    }
}

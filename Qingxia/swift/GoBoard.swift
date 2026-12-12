import Foundation

// MARK: - 基础类型

enum Stone: Int {
    case empty = 0
    case black = 1
    case white = 2

    var opponent: Stone {
        switch self {
        case .black: return .white
        case .white: return .black
        case .empty: return .empty
        }
    }
}

struct GoMove: Equatable {
    let color: Stone
    let x: Int
    let y: Int
    let isPass: Bool

    static func pass(_ color: Stone) -> GoMove {
        GoMove(color: color, x: -1, y: -1, isPass: true)
    }

    static func == (lhs: GoMove, rhs: GoMove) -> Bool {
        lhs.color == rhs.color && lhs.x == rhs.x && lhs.y == rhs.y && lhs.isPass == rhs.isPass
    }
}

// MARK: - 坐标转换（KataGo 使用 GTP 坐标：列 A-T 跳过 I，行 1 在下）

enum GoCoords {
    static let letters = Array("ABCDEFGHJKLMNOPQRST")

    static func kataGo(x: Int, y: Int, size: Int) -> String {
        guard letters.indices.contains(x), x < size, y >= 0, y < size else { return "pass" }
        return String(letters[x]) + String(size - y)
    }

    static func parseKataGo(_ string: String, size: Int) -> (x: Int, y: Int)? {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = s.first, let x = letters.firstIndex(of: first), x < size else { return nil }
        guard let row = Int(s.dropFirst()), row >= 1, row <= size else { return nil }
        return (x, size - row)
    }

    static func sgf(x: Int, y: Int) -> String {
        guard (0..<26).contains(x), (0..<26).contains(y) else { return "" }
        let a = Character(UnicodeScalar(UInt8(97 + x)))
        let b = Character(UnicodeScalar(UInt8(97 + y)))
        return String(a) + String(b)
    }

    static func parseSGF(_ string: String, size: Int) -> (x: Int, y: Int)? {
        let bytes = string.utf8
        guard bytes.count == 2, let a = bytes.first, let b = bytes.last else { return nil }
        let x = Int(a) - 97
        let y = Int(b) - 97
        guard x >= 0, x < size, y >= 0, y < size else { return nil }
        return (x, y)
    }
}

// MARK: - 轻量围棋规则层（原型用：落子、提子、自杀、简单劫）

struct GoPosition {
    let size: Int
    private(set) var stones: [Stone]
    private(set) var lastMove: GoMove?
    private(set) var koPoint: Int?
    private(set) var captures: [Int: Int]

    init(size: Int) {
        self.size = size
        self.stones = Array(repeating: .empty, count: size * size)
        self.lastMove = nil
        self.koPoint = nil
        self.captures = [Stone.black.rawValue: 0, Stone.white.rawValue: 0]
    }

    /// 根节点摆子不触发提子，也不改变轮次、劫点或最后一手。
    init(size: Int, setupBlack: [String], setupWhite: [String]) {
        self.init(size: size)
        for (color, points) in [(Stone.black, setupBlack), (Stone.white, setupWhite)] {
            for point in points {
                if let (x, y) = GoCoords.parseSGF(point, size: size) {
                    stones[y * size + x] = color
                }
            }
        }
    }

    func index(x: Int, y: Int) -> Int { y * size + x }

    func stone(x: Int, y: Int) -> Stone {
        guard x >= 0, x < size, y >= 0, y < size else { return .empty }
        return stones[index(x: x, y: y)]
    }

    func neighbors(of index: Int) -> [Int] {
        let x = index % size
        let y = index / size
        var result: [Int] = []
        if x > 0 { result.append(index - 1) }
        if x < size - 1 { result.append(index + 1) }
        if y > 0 { result.append(index - size) }
        if y < size - 1 { result.append(index + size) }
        return result
    }

    private func groupAndLiberties(in board: [Stone], at start: Int) -> (stones: Set<Int>, liberties: Set<Int>) {
        let color = board[start]
        guard color != .empty else { return ([], []) }
        var group: Set<Int> = [start]
        var liberties: Set<Int> = []
        var stack = [start]
        while let current = stack.popLast() {
            for neighbor in neighbors(of: current) {
                if board[neighbor] == .empty {
                    liberties.insert(neighbor)
                } else if board[neighbor] == color && !group.contains(neighbor) {
                    group.insert(neighbor)
                    stack.append(neighbor)
                }
            }
        }
        return (group, liberties)
    }

    /// 返回是否成功落子。pass 总是成功。
    mutating func play(_ move: GoMove) -> Bool {
        guard move.color != .empty else { return false }
        if move.isPass {
            lastMove = move
            koPoint = nil
            return true
        }
        guard move.x >= 0, move.x < size, move.y >= 0, move.y < size else { return false }
        let idx = index(x: move.x, y: move.y)
        guard stones[idx] == .empty else { return false }
        if let koPoint, koPoint == idx { return false }

        let color = move.color
        let opponent = color.opponent
        var board = stones
        board[idx] = color

        var capturedPoints: [Int] = []
        for neighbor in neighbors(of: idx) where board[neighbor] == opponent {
            let group = groupAndLiberties(in: board, at: neighbor)
            if group.liberties.isEmpty {
                for point in group.stones {
                    board[point] = .empty
                    capturedPoints.append(point)
                }
            }
        }

        let own = groupAndLiberties(in: board, at: idx)
        guard !own.liberties.isEmpty else { return false } // 自杀手

        stones = board
        captures[color.rawValue, default: 0] += capturedPoints.count
        lastMove = move

        // 简单劫：只提一子且自身只剩一气（即被提点）时，禁止立即回提
        if capturedPoints.count == 1, own.stones.count == 1,
           own.liberties.count == 1,
           let captured = capturedPoints.first,
           own.liberties.contains(captured) {
            koPoint = captured
        } else {
            koPoint = nil
        }
        return true
    }

    /// 回放一手，失败时保持原局不变。
    mutating func playOrIgnore(_ move: GoMove) {
        _ = play(move)
    }
}

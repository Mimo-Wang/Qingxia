import Foundation
import UniformTypeIdentifiers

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
        guard letters.indices.contains(x), y >= 0, y < size else { return "pass" }
        return String(letters[x]) + String(size - y)
    }

    static func parseKataGo(_ string: String, size: Int) -> (x: Int, y: Int)? {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = s.first, let x = letters.firstIndex(of: first) else { return nil }
        guard let row = Int(s.dropFirst()), row >= 1, row <= size else { return nil }
        return (x, size - row)
    }

    static func sgf(x: Int, y: Int) -> String {
        let a = Character(UnicodeScalar(UInt8(97 + x)))
        let b = Character(UnicodeScalar(UInt8(97 + y)))
        return String(a) + String(b)
    }

    static func parseSGF(_ string: String, size: Int) -> (x: Int, y: Int)? {
        let scalars = Array(string.lowercased().unicodeScalars)
        guard scalars.count >= 2 else { return nil }
        let x = Int(scalars[0].value - 97)
        let y = Int(scalars[1].value - 97)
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
        if capturedPoints.count == 1,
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

// MARK: - 最小 SGF 读写（主线；忽略变化图）

struct SGFGame {
    var size: Int = 19
    var komi: Double = 7.5
    var rules: String = "chinese"
    var setupBlack: [String] = []
    var setupWhite: [String] = []
    var moves: [GoMove] = []
}

enum SGF {
    static let type = UTType(filenameExtension: "sgf") ?? .plainText

    /// 只保留根节点主线，丢弃括号内的变化图。
    static func stripVariations(_ text: String) -> String {
        var depth = 0
        var output = ""
        for ch in text {
            if ch == "(" {
                depth += 1
                continue
            }
            if ch == ")" {
                depth = max(0, depth - 1)
                continue
            }
            if depth == 1 { output.append(ch) }
        }
        return output
    }

    static func parse(_ text: String) -> SGFGame {
        let body = stripVariations(text)
        var game = SGFGame()
        game.size = intProperty("SZ", in: body) ?? 19
        game.komi = doubleProperty("KM", in: body) ?? 7.5
        if let rules = stringProperty("RU", in: body) {
            game.rules = rules.lowercased().contains("jap") ? "japanese" : "chinese"
        }
        game.setupBlack = multiPointProperty("AB", in: body, size: game.size)
        game.setupWhite = multiPointProperty("AW", in: body, size: game.size)

        let pattern = try? NSRegularExpression(pattern: "(?<![A-Z])([BW])\\[([^\\]]*)\\]")
        let range = NSRange(body.startIndex..., in: body)
        if let pattern {
            let matches = pattern.matches(in: body, range: range)
            let nextColor: (Bool) -> Stone = { isBlack in isBlack ? .black : .white }
            for match in matches {
                guard let colorRange = Range(match.range(at: 1), in: body),
                      let coordRange = Range(match.range(at: 2), in: body) else { continue }
                let isBlack = String(body[colorRange]) == "B"
                let coord = String(body[coordRange])
                if coord.isEmpty || coord == "tt" {
                    game.moves.append(.pass(nextColor(isBlack)))
                } else if let point = GoCoords.parseSGF(coord, size: game.size) {
                    game.moves.append(GoMove(color: nextColor(isBlack), x: point.x, y: point.y, isPass: false))
                }
            }
        }
        return game
    }

    static func encode(size: Int, komi: Double, rules: String, position: GoPosition, moves: [GoMove]) -> String {
        var pieces = ["(;FF[4]GM[1]SZ[\(size)]KM[\(komi)]RU[\(rules)]"]
        for y in 0..<size {
            for x in 0..<size {
                let stone = position.stone(x: x, y: y)
                if stone != .empty {
                    let tag = stone == .black ? "AB" : "AW"
                    pieces.append("\(tag)[\(GoCoords.sgf(x: x, y: y))]")
                }
            }
        }
        for move in moves {
            let tag = move.color == .black ? "B" : "W"
            if move.isPass {
                pieces.append("\(tag)[]")
            } else {
                pieces.append("\(tag)[\(GoCoords.sgf(x: move.x, y: move.y))]")
            }
        }
        pieces.append(")")
        return pieces.joined()
    }

    // MARK: private helpers

    private static func intProperty(_ key: String, in body: String) -> Int? {
        guard let value = stringProperty(key, in: body) else { return nil }
        return Int(value)
    }

    private static func doubleProperty(_ key: String, in body: String) -> Double? {
        guard let value = stringProperty(key, in: body) else { return nil }
        return Double(value)
    }

    private static func stringProperty(_ key: String, in body: String) -> String? {
        let pattern = "\(key)\\[([^\\]]*)\\]"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let range = Range(match.range(at: 1), in: body) else { return nil }
        return String(body[range])
    }

    private static func multiPointProperty(_ key: String, in body: String, size: Int) -> [String] {
        // 用拼接构造正则，避免 Swift 字符串中 \( 与 \[ 的转义歧义
        let pattern = key + "((?:" + "\\[" + "[^\\]]*" + "\\]" + ")+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
              let valueRange = Range(match.range(at: 1), in: body) else { return [] }
        let value = String(body[valueRange])
        let pointPattern = "\\[([^\\]]*)\\]"
        guard let pointRegex = try? NSRegularExpression(pattern: pointPattern) else { return [] }
        let points = pointRegex.matches(in: value, range: NSRange(value.startIndex..., in: value))
        return points.compactMap {
            guard let r = Range($0.range(at: 1), in: value) else { return nil }
            return GoCoords.parseSGF(String(value[r]), size: size) == nil ? nil : String(value[r])
        }
    }
}

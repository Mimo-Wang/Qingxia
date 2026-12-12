import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// 每个节点保存自己的值类型局面。改变分支顺序无需重算提子和劫点。
final class GameNode: Identifiable, Hashable {
    let id = UUID()
    fileprivate(set) weak var parent: GameNode?
    fileprivate(set) var children: [GameNode] = []
    let move: GoMove?
    var comment: String
    let depth: Int
    fileprivate let level: Int
    let position: GoPosition
    fileprivate var properties: [String: [String]] = [:]

    fileprivate init(parent: GameNode?, move: GoMove?, position: GoPosition, comment: String = "") {
        self.parent = parent
        self.move = move
        self.position = position
        self.comment = comment
        depth = (parent?.depth ?? 0) + (move == nil ? 0 : 1)
        level = (parent?.level ?? -1) + 1
    }

    static func == (lhs: GameNode, rhs: GameNode) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var path: [GameNode] {
        var result: [GameNode] = []
        var cursor: GameNode? = self
        while let node = cursor {
            result.append(node)
            cursor = node.parent
        }
        return result.reversed()
    }

    var moves: [GoMove] { path.compactMap(\.move) }

    fileprivate func append(_ move: GoMove?, comment: String = "") -> GameNode? {
        var next = position
        if let move, !next.play(move) { return nil }
        let child = GameNode(parent: self, move: move, position: next, comment: comment)
        children.append(child)
        return child
    }
}

final class GameTree {
    let root: GameNode
    private var cursor: GameNode
    let size: Int
    var komi: Double
    var rules: String
    let setupBlack: [String]
    let setupWhite: [String]
    let initialPlayer: Stone
    var title = ""
    var blackName = ""
    var whiteName = ""

    init(size: Int = 19, komi: Double = 7.5, rules: String = "chinese",
         setupBlack: [String] = [], setupWhite: [String] = [], initialPlayer: Stone? = nil) {
        self.size = size
        self.komi = komi
        self.rules = rules
        self.setupBlack = setupBlack
        self.setupWhite = setupWhite
        self.initialPlayer = initialPlayer ?? (setupBlack.count >= 2 && setupWhite.isEmpty ? .white : .black)
        let start = GoPosition(size: size, setupBlack: setupBlack, setupWhite: setupWhite)
        let node = GameNode(parent: nil, move: nil, position: start)
        root = node
        cursor = node
    }

    var current: GameNode {
        get { cursor }
        set { if newValue.path.first === root { cursor = newValue } }
    }
    var initialPosition: GoPosition { root.position }
    var position: GoPosition { current.position }
    func position(at node: GameNode) -> GoPosition { node.position }
    var moves: [GoMove] { current.moves }
    var nextPlayer: Stone { position.lastMove?.color.opponent ?? initialPlayer }
    var mainLine: [GameNode] {
        var line = [root]
        while let child = line.last?.children.first { line.append(child) }
        return line
    }

    func node(id: UUID) -> GameNode? {
        var stack = [root]
        while let node = stack.popLast() {
            if node.id == id { return node }
            stack.append(contentsOf: node.children)
        }
        return nil
    }

    @discardableResult
    func play(_ move: GoMove) -> Bool {
        if let existing = cursor.children.first(where: { $0.move == move }) {
            cursor = existing
        } else if let child = cursor.append(move) {
            cursor = child
        } else { return false }
        return true
    }

    @discardableResult
    func back() -> Bool {
        guard let parent = cursor.parent else { return false }
        cursor = parent
        return true
    }

    @discardableResult
    func forward(_ index: Int = 0) -> Bool {
        guard cursor.children.indices.contains(index) else { return false }
        cursor = cursor.children[index]
        return true
    }

    @discardableResult
    func promote(_ node: GameNode) -> Bool {
        let path = node.path
        guard path.first === root else { return false }
        var changed = false
        for child in path.dropFirst() {
            guard let parent = child.parent, let index = parent.children.firstIndex(of: child), index > 0 else { continue }
            parent.children.remove(at: index)
            parent.children.insert(child, at: 0)
            changed = true
        }
        return changed
    }

    @discardableResult
    func delete(_ node: GameNode) -> Bool {
        guard let parent = node.parent, node.path.first === root,
              let index = parent.children.firstIndex(of: node) else { return false }
        if cursor.path.contains(node) { cursor = parent }
        parent.children.remove(at: index)
        node.parent = nil
        return true
    }
}

enum SGF {
    #if canImport(UniformTypeIdentifiers)
    @available(macOS 11.0, iOS 14.0, *)
    static var type: UTType { UTType(importedAs: "com.example.qingxia.sgf", conformingTo: .plainText) }
    #endif

    static func parse(_ text: String) throws -> GameTree {
        guard text.utf8.count <= 8 * 1024 * 1024 else { throw SGFError(detail: "文件超过 8 MiB") }
        var parser = SGFParser(bytes: Array(text.utf8))
        return try parser.parse()
    }

    private static func value(_ string: String) -> String {
        let escaped = string.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "]", with: "\\]")
        return "[\(escaped)]"
    }

    static func encode(_ tree: GameTree) -> String {
        var text = "(;FF[4]GM[1]CA[UTF-8]SZ[\(tree.size)]KM[\(tree.komi)]RU" + value(tree.rules)
        text += tree.initialPlayer == .white ? "PL[W]" : "PL[B]"
        if !tree.title.isEmpty { text += "GN" + value(tree.title) }
        if !tree.blackName.isEmpty { text += "PB" + value(tree.blackName) }
        if !tree.whiteName.isEmpty { text += "PW" + value(tree.whiteName) }
        if !tree.setupBlack.isEmpty { text += "AB" + tree.setupBlack.map(value).joined() }
        if !tree.setupWhite.isEmpty { text += "AW" + tree.setupWhite.map(value).joined() }

        // 单子沿序列直接写，多个子节点才分别加括号。显式栈避免长谱递归。
        var stack: [(node: GameNode?, branch: Bool)] = [(tree.root, false)]
        while let (item, branch) = stack.popLast() {
            guard let node = item else { text += ")"; continue }
            if branch {
                text += "("
                stack.append((nil, false))
            }
            if node !== tree.root { text += ";" }
            if let move = node.move {
                text += move.color == .black ? "B" : "W"
                text += value(move.isPass ? "" : GoCoords.sgf(x: move.x, y: move.y))
            }
            if !node.comment.isEmpty { text += "C" + value(node.comment) }
            for key in node.properties.keys.sorted() {
                text += key + (node.properties[key] ?? []).map(value).joined()
            }
            for child in node.children.reversed() {
                stack.append((child, node.children.count > 1))
            }
        }
        return text + ")"
    }
}

private struct SGFError: LocalizedError {
    let detail: String
    var errorDescription: String? { "棋谱读取失败：\(detail)" }
}

private typealias Properties = [String: [String]]

private struct SGFParser {
    let bytes: [UInt8]
    var index = 0
    var count = 0
    var valueCount = 0
    var byte: UInt8? { index < bytes.count ? bytes[index] : nil }

    func error(_ message: String) -> SGFError {
        SGFError(detail: "\(message)（字节 \(index + 1)）")
    }

    mutating func skipWhitespace() {
        while let b = byte, b == 32 || (9...13).contains(b) { index += 1 }
    }

    mutating func take(_ token: UInt8) -> Bool {
        skipWhitespace()
        guard byte == token else { return false }
        index += 1
        return true
    }

    // 在属性值中只有反斜杠和未转义的右中括号具有特殊含义。
    mutating func value() throws -> String {
        var result: [UInt8] = []
        while var b = byte {
            index += 1
            if b == 93 { return String(decoding: result, as: UTF8.self) }
            let escaped = b == 92
            if escaped {
                guard let literal = byte else { break }
                index += 1
                b = literal
            }
            if b == 10 || b == 13 {
                if byte == (b == 10 ? 13 : 10) { index += 1 }
                if !escaped { result.append(10) }
            } else {
                result.append(b)
            }
        }
        throw error("属性值缺少 ]")
    }

    mutating func properties() throws -> Properties {
        count += 1
        guard count <= 20000 else { throw error("节点超过 20000 个") }
        var fields: Properties = [:]
        skipWhitespace()
        while let first = byte, (65...90).contains(first) {
            let start = index
            while let b = byte, (65...90).contains(b) { index += 1 }
            let key = String(decoding: bytes[start..<index], as: UTF8.self)
            guard take(91) else { throw error("\(key) 缺少 [") }
            repeat {
                valueCount += 1
                guard valueCount <= 100000 else { throw error("属性值过多") }
                fields[key, default: []].append(try value())
            } while take(91)
        }
        for key in ["SZ", "KM", "RU", "B", "W", "PL", "C", "GM", "GN", "PB", "PW"] {
            if let values = fields[key], values.count != 1 { throw error("\(key) 属性重复") }
        }
        return fields
    }

    func points(_ values: [String], size: Int) throws -> [String] {
        var points: [String] = []
        var seen = Set<String>()
        for value in values {
            let ends = value.components(separatedBy: ":")
            guard ends.count <= 2, let (x, y) = GoCoords.parseSGF(ends[0], size: size),
                  let (right, bottom) = GoCoords.parseSGF(ends[ends.count - 1], size: size),
                  x <= right, y <= bottom else { throw error("摆子坐标无效") }
            for row in y...bottom {
                for column in x...right {
                    let point = GoCoords.sgf(x: column, y: row)
                    if seen.insert(point).inserted { points.append(point) }
                }
            }
        }
        return points
    }

    func makeTree(_ fields: inout Properties) throws -> GameTree {
        func pop(_ key: String) -> String? { fields.removeValue(forKey: key)?.first }
        guard (pop("GM") ?? "1") == "1" else { throw error("仅支持围棋") }
        guard let size = Int(pop("SZ") ?? "19"), (2...19).contains(size) else { throw error("棋盘大小无效") }
        guard let komi = Double(pop("KM") ?? "7.5"), komi.isFinite else { throw error("贴目无效") }
        let rules = pop("RU") ?? "chinese"
        let black = try points(fields.removeValue(forKey: "AB") ?? [], size: size)
        let white = try points(fields.removeValue(forKey: "AW") ?? [], size: size)
        let empty = try points(fields["AE"] ?? [], size: size)
        guard Set(black).isDisjoint(with: white), Set(empty).isDisjoint(with: black + white) else {
            throw error("摆子坐标冲突")
        }
        if let raw = fields["HA"]?.first {
            guard let n = Int(raw), (0...size * size).contains(n), fields["HA"]?.count == 1 else {
                throw error("让子数无效")
            }
        }
        var player: Stone?
        if let pl = pop("PL") {
            guard pl == "B" || pl == "W" else { throw error("PL 无效") }
            player = pl == "B" ? .black : .white
        } else if let ha = fields["HA"]?.first, let handicap = Int(ha), handicap >= 2 {
            player = .white
        }
        let tree = GameTree(size: size, komi: komi, rules: rules, setupBlack: black,
                            setupWhite: white, initialPlayer: player)
        tree.title = pop("GN") ?? ""
        tree.blackName = pop("PB") ?? ""
        tree.whiteName = pop("PW") ?? ""
        fields.removeValue(forKey: "FF")
        fields.removeValue(forKey: "CA")
        return tree
    }

    func append(_ fields: inout Properties, to parent: GameNode) throws -> GameNode {
        guard parent.level < 2048 else { throw error("单条路径超过 2048 层") }
        if ["AB", "AW", "AE", "PL", "SZ"].contains(where: { fields[$0] != nil }) {
            throw error("仅支持在根节点设置棋盘与先手")
        }
        let black = fields.removeValue(forKey: "B")?.first
        let white = fields.removeValue(forKey: "W")?.first
        guard black == nil || white == nil else { throw error("同一节点同时有黑白着手") }
        var move: GoMove?
        if let point = black ?? white {
            let color: Stone = black == nil ? .white : .black
            if point.isEmpty || point == "tt" {
                move = .pass(color)
            } else if let (x, y) = GoCoords.parseSGF(point, size: parent.position.size) {
                move = GoMove(color: color, x: x, y: y, isPass: false)
            } else { throw error("着手坐标无效") }
        }
        guard let node = parent.append(move) else { throw error("第 \(parent.depth + 1) 手不合法") }
        return node
    }

    mutating func parse() throws -> GameTree {
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { index = 3 }
        guard take(40), take(59) else { throw error("缺少棋谱根节点") }
        var fields = try properties()
        let tree = try makeTree(&fields)
        var node = tree.root
        // 兼容把首手直接写在根节点的棋谱，输出时拆成标准序列。
        if fields["B"] != nil || fields["W"] != nil {
            for key in ["HA", "AE", "BR", "WR", "BT", "WT", "DT", "EV", "RO", "RE", "PC", "TM", "OT", "GC", "AP"] {
                tree.root.properties[key] = fields.removeValue(forKey: key)
            }
            node = try append(&fields, to: node)
        }
        node.comment = fields.removeValue(forKey: "C")?.first ?? ""
        node.properties = fields

        var forks: [GameNode] = []
        var closedBranch = false
        while true {
            if take(40) {
                forks.append(node)
                guard take(59) else { throw error("变化图缺少节点") }
                closedBranch = false
            } else if take(41) {
                guard let fork = forks.popLast() else { break }
                node = fork
                closedBranch = true
                continue
            } else if closedBranch || !take(59) {
                throw error("节点或括号结构不完整")
            }
            fields = try properties()
            node = try append(&fields, to: node)
            node.comment = fields.removeValue(forKey: "C")?.first ?? ""
            node.properties = fields
        }
        skipWhitespace()
        guard byte == nil else { throw error("仅支持单局，结束括号后仍有内容") }
        return tree
    }
}


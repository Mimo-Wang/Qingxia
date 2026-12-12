import SwiftUI

/// One transform for rendering, Pencil hover and touch, including the coordinate gutter.
private struct GridGeometry {
    let n: Int
    let side: CGFloat
    let step: CGFloat
    let inset: CGFloat

    init(_ n: Int, _ side: CGFloat, coordinates: Bool) {
        self.n = n
        self.side = side
        step = side / (CGFloat(n - 1) + (coordinates ? 2.55 : 1.38))
        inset = (side - CGFloat(n - 1) * step) / 2
    }

    func point(_ x: Int, _ y: Int) -> CGPoint {
        CGPoint(x: inset + CGFloat(x) * step, y: inset + CGFloat(y) * step)
    }

    func hit(_ location: CGPoint) -> Int? {
        guard step > 0 else { return nil }
        let x = Int(((location.x - inset) / step).rounded())
        let y = Int(((location.y - inset) / step).rounded())
        guard (0..<n).contains(x), (0..<n).contains(y) else { return nil }
        return y * n + x
    }
}

struct BoardView: View {
    @ObservedObject var store: GameStore
    @AppStorage("board.coordinates") private var coordinates = true
    @AppStorage("board.numbers") private var numbers = false
    @AppStorage("board.candidates") private var hints = true
    @State private var hover: Int?

    var body: some View {
        GeometryReader { geo in
            let g = GridGeometry(store.boardSize, min(geo.size.width, geo.size.height), coordinates: coordinates)
            Canvas { context, _ in
                drawGrid(context, g)
                drawPosition(context, g)
            }
            .frame(width: g.side, height: g.side)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = g.hit(p)
                case .ended: hover = nil
                }
            }
            .onTapGesture { point in
                guard let i = g.hit(point) else { return }
                store.tap(x: i % g.n, y: i / g.n)
            }
            .accessibilityLabel("\(g.n) 路棋盘，第 \(store.currentTurn) 手")
            .accessibilityChildren {
                ForEach(0..<(g.n * g.n), id: \.self) { i in
                    let x = i % g.n, y = i / g.n
                    let stone = store.position.stone(x: x, y: y)
                    let name = stone == .empty ? "空" : (stone == .black ? "黑" : "白")
                    Button("\(GoCoords.kataGo(x: x, y: y, size: g.n)) \(name)") { store.tap(x: x, y: y) }
                        .frame(width: g.step, height: g.step).position(g.point(x, y))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func drawGrid(_ c: GraphicsContext, _ g: GridGeometry) {
        let side = g.side, d = g.step
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let wood = Gradient(colors: [Color(red: 0.99, green: 0.84, blue: 0.60),
                                     Color(red: 0.93, green: 0.74, blue: 0.46),
                                     Color(red: 0.87, green: 0.65, blue: 0.37)])
        c.fill(Path(roundedRect: rect, cornerRadius: 10), with: .linearGradient(wood, startPoint: .zero, endPoint: CGPoint(x: side, y: side)))
        let ink = Color(red: 0.20, green: 0.13, blue: 0.08)
        var grid = Path()
        for i in 0..<g.n {
            grid.move(to: g.point(i, 0)); grid.addLine(to: g.point(i, g.n - 1))
            grid.move(to: g.point(0, i)); grid.addLine(to: g.point(g.n - 1, i))
            if coordinates, GoCoords.letters.indices.contains(i) {
                let p = g.point(i, i)
                for edge in [g.inset * 0.32, side - g.inset * 0.32] {
                    label(String(GoCoords.letters[i]), CGPoint(x: p.x, y: edge), min(15, d * 0.45), ink, c)
                    label(String(g.n - i), CGPoint(x: edge, y: p.y), min(15, d * 0.45), ink, c)
                }
            }
        }
        c.stroke(grid, with: .color(ink.opacity(0.86)), lineWidth: max(0.55, min(1.15, d * 0.03)))
        c.stroke(Path(rect.insetBy(dx: g.inset, dy: g.inset)), with: .color(ink), lineWidth: 1.2)
        let stars: [Int] = g.n == 19 ? [3,9,15] : (g.n == 13 ? [3,6,9] : (g.n == 9 ? [2,4,6] : []))
        for x in stars {
            for y in stars where g.n == 19 || (x == g.n / 2) == (y == g.n / 2) {
                c.fill(disc(g.point(x, y), max(1.5, d * 0.092)), with: .color(ink))
            }
        }
    }

    private func drawPosition(_ c: GraphicsContext, _ g: GridGeometry) {
        // Replay PV locally so captures, passes, and reoccupation are reflected in the preview only.
        var position = store.position
        let pv = store.pvMoves
        var labels: [Int: Int] = [:]
        if pv.isEmpty && numbers {
            for (index, move) in store.moves.enumerated() where !move.isPass {
                labels[move.y * g.n + move.x] = index + 1
            }
        }
        for (index, move) in pv.enumerated() {
            guard position.play(move) else { break }
            if !move.isPass { labels[move.y * g.n + move.x] = index + 1 }
        }
        let values = store.heatmap == .ownership ? store.ownership : store.policy
        let d = g.step
        for (i, stone) in position.stones.enumerated() {
            let p = g.point(i % g.n, i / g.n)
            if pv.isEmpty, store.heatmap != .none, let values, values.indices.contains(i) {
                let v = values[i]
                if store.heatmap == .ownership {
                    let color: Color = v > 0 ? .black : .white
                    let width = d * 0.84 * CGFloat(min(1, abs(v)).squareRoot())
                    c.fill(Path(CGRect(x: p.x - width/2, y: p.y - width/2, width: width, height: width)), with: .color(color.opacity(0.68)))
                } else if v > 0 {
                    c.fill(disc(p, d * 0.47), with: .color(Color.red.opacity(min(0.84, v.squareRoot() * 2))))
                }
            }
            guard stone != .empty else { continue }
            drawStone(stone, c, p, d)
            let ink: Color = stone == .black ? .white : .black
            if let number = labels[i] {
                label(String(number), p, d * (number > 99 ? 0.35 : 0.46), ink, c)
            } else if let last = position.lastMove, !last.isPass, last.y * g.n + last.x == i {
                c.stroke(disc(p, d * 0.16), with: .color(ink), lineWidth: max(1.35, d * 0.055))
            }
        }
        if pv.isEmpty && hints && store.heatmap == .none {
            for (index, info) in store.candidates.prefix(10).enumerated() {
                guard let xy = GoCoords.parseKataGo(info.move, size: g.n) else { continue }
                let p = g.point(xy.x, xy.y)
                c.fill(disc(p, d * 0.455), with: .color(ReviewStyle.rank(index)))
                if d >= 32 {
                    let percent = info.winrate.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
                    label("\(index + 1) · \(percent)", CGPoint(x: p.x, y: p.y - d * 0.12), d * 0.20, .white, c)
                    label(ReviewStyle.score(info.scoreLead), CGPoint(x: p.x, y: p.y + d * 0.12), d * 0.235, .white, c)
                } else {
                    label(String(index + 1), p, d * 0.49, .white, c)
                }
            }
        }
        if let pending = store.pendingMove {
            let p = g.point(pending.x, pending.y)
            drawStone(pending.color, c, p, d)
            c.stroke(disc(p, d * 0.52), with: .color(.orange), lineWidth: max(2, d * 0.09))
        } else if let hover, position.stones.indices.contains(hover), position.stones[hover] == .empty {
            c.fill(disc(g.point(hover % g.n, hover / g.n), d * 0.43), with: .color((store.nextColor == .black ? Color.black : .white).opacity(0.45)))
        }
    }

    private func drawStone(_ stone: Stone, _ c: GraphicsContext, _ p: CGPoint, _ d: CGFloat) {
        let r = d * 0.47
        c.fill(disc(CGPoint(x: p.x + r * 0.05, y: p.y + r * 0.10), r), with: .color(.black.opacity(0.23)))
        let shades: [Color] = stone == .black ? [Color(white: 0.34), Color(white: 0.10), .black] : [.white, Color(white: 0.95), Color(white: 0.72)]
        let light = CGPoint(x: p.x - r * 0.32, y: p.y - r * 0.38)
        c.fill(disc(p, r), with: .radialGradient(Gradient(colors: shades), center: light, startRadius: 0, endRadius: r * 1.5))
    }

    private func disc(_ p: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2*r, height: 2*r))
    }

    private func label(_ text: String, _ p: CGPoint, _ size: CGFloat, _ ink: Color, _ c: GraphicsContext) {
        c.draw(Text(text).font(.system(size: size, weight: .semibold, design: .rounded)).foregroundColor(ink), at: p)
    }
}

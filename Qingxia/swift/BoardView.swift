import SwiftUI
import Foundation

struct BoardView: View {
    @ObservedObject var store: GameStore

    var body: some View {
        GeometryReader { geo in
            let cell = min(geo.size.width, geo.size.height) * 0.9 / CGFloat(max(1, store.boardSize - 1))
            let gridSide = cell * CGFloat(max(1, store.boardSize - 1))
            let ox = (geo.size.width - gridSide) / 2
            let oy = (geo.size.height - gridSide) / 2

            ZStack {
                Canvas { context, _ in
                    drawBoard(context: context, cell: cell, ox: ox, oy: oy)
                    drawHeatmap(context: context, cell: cell, ox: ox, oy: oy)
                    drawCandidates(context: context, cell: cell, ox: ox, oy: oy)
                    drawStones(context: context, cell: cell, ox: ox, oy: oy)
                    drawPV(context: context, cell: cell, ox: ox, oy: oy)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let x = Int(round((location.x - ox) / cell))
                let y = Int(round((location.y - oy) / cell))
                guard x >= 0, x < store.boardSize, y >= 0, y < store.boardSize else { return }
                let dx = location.x - (ox + cell * CGFloat(x))
                let dy = location.y - (oy + cell * CGFloat(y))
                guard hypot(dx, dy) <= cell * 0.48 else { return }
                store.play(x: x, y: y)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: - 绘制

    private func drawBoard(context: GraphicsContext, cell: CGFloat, ox: CGFloat, oy: CGFloat) {
        let n = store.boardSize
        let boardRect = CGRect(
            x: ox - cell * 0.65,
            y: oy - cell * 0.65,
            width: cell * CGFloat(n - 1) + cell * 1.3,
            height: cell * CGFloat(n - 1) + cell * 1.3
        )
        context.fill(Path(roundedRect: boardRect, cornerRadius: cell * 0.12),
                     with: .color(Color(red: 0.87, green: 0.70, blue: 0.46)))

        var grid = Path()
        for i in 0..<n {
            let offset = cell * CGFloat(i)
            grid.move(to: CGPoint(x: ox, y: oy + offset))
            grid.addLine(to: CGPoint(x: ox + cell * CGFloat(n - 1), y: oy + offset))
            grid.move(to: CGPoint(x: ox + offset, y: oy))
            grid.addLine(to: CGPoint(x: ox + offset, y: oy + cell * CGFloat(n - 1)))
        }
        context.stroke(grid, with: .color(Color.black.opacity(0.82)), lineWidth: max(0.6, cell * 0.035))

        let stars: [Int]
        switch n {
        case 19: stars = [3, 9, 15]
        case 13: stars = [3, 6, 9]
        case 9: stars = [2, 4, 6]
        default: stars = []
        }
        for y in stars {
            for x in stars {
                let p = center(x: x, y: y, cell: cell, ox: ox, oy: oy)
                let r = max(1.5, cell * 0.07)
                context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                             with: .color(.black))
            }
        }
    }

    private func drawHeatmap(context: GraphicsContext, cell: CGFloat, ox: CGFloat, oy: CGFloat) {
        let n = store.boardSize
        switch store.heatmap {
        case .none:
            return
        case .ownership:
            guard let values = store.ownership else { return }
            for y in 0..<n {
                for x in 0..<n {
                    let idx = y * n + x
                    guard idx < values.count else { continue }
                    let v = values[idx]
                    let color: Color
                    let opacity = min(0.6, abs(v) * 0.6)
                    if v >= 0 {
                        color = Color.black.opacity(opacity)
                    } else {
                        color = Color.white.opacity(opacity)
                    }
                    let p = center(x: x, y: y, cell: cell, ox: ox, oy: oy)
                    let side = cell * 0.88
                    context.fill(Path(CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)),
                                 with: .color(color))
                }
            }
        case .policy:
            guard let values = store.policy else { return }
            for y in 0..<n {
                for x in 0..<n {
                    let idx = y * n + x
                    guard idx < values.count else { continue }
                    let opacity = min(0.65, max(0, values[idx]) * 2.5)
                    let p = center(x: x, y: y, cell: cell, ox: ox, oy: oy)
                    let side = cell * 0.88
                    context.fill(Path(CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)),
                                 with: .color(Color.red.opacity(opacity)))
                }
            }
        }
    }

    private func drawCandidates(context: GraphicsContext, cell: CGFloat, ox: CGFloat, oy: CGFloat) {
        let candidates = Array(store.candidates.prefix(10))
        guard let best = candidates.first?.winrate else { return }
        for info in candidates {
            guard let point = GoCoords.parseKataGo(info.move, size: store.boardSize) else { continue }
            let p = center(x: point.x, y: point.y, cell: cell, ox: ox, oy: oy)
            let relative = (info.winrate ?? best) - best
            let base: Color = relative >= -0.001 ? .green : .blue
            let opacity = min(0.75, 0.25 + Double(info.visits ?? 0) / 2000.0)
            let radius = cell * 0.42
            context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                                width: radius * 2, height: radius * 2)),
                         with: .color(base.opacity(opacity)))
            context.stroke(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                                  width: radius * 2, height: radius * 2)),
                           with: .color(base.opacity(min(1, opacity + 0.2))),
                           lineWidth: max(0.8, cell * 0.04))
        }
    }

    private func drawStones(context: GraphicsContext, cell: CGFloat, ox: CGFloat, oy: CGFloat) {
        let n = store.boardSize
        for y in 0..<n {
            for x in 0..<n {
                let stone = store.position.stone(x: x, y: y)
                guard stone != .empty else { continue }
                let p = center(x: x, y: y, cell: cell, ox: ox, oy: oy)
                let radius = cell * 0.46
                let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)

                if stone == .black {
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(
                                    Gradient(colors: [Color(white: 0.32), Color(white: 0.06)]),
                                    center: CGPoint(x: p.x - radius * 0.25, y: p.y - radius * 0.3),
                                    startRadius: 0,
                                    endRadius: radius * 1.4))
                } else {
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(
                                    Gradient(colors: [.white, Color(white: 0.78)]),
                                    center: CGPoint(x: p.x - radius * 0.25, y: p.y - radius * 0.3),
                                    startRadius: 0,
                                    endRadius: radius * 1.4))
                }

                if let last = store.position.lastMove, !last.isPass, last.x == x, last.y == y {
                    let markerRadius = radius * 0.28
                    let markerColor: Color = stone == .black ? .white : .black
                    context.stroke(Path(ellipseIn: CGRect(x: p.x - markerRadius, y: p.y - markerRadius,
                                                          width: markerRadius * 2, height: markerRadius * 2)),
                                   with: .color(markerColor.opacity(0.9)),
                                   lineWidth: max(1, cell * 0.045))
                }
            }
        }
    }

    private func drawPV(context: GraphicsContext, cell: CGFloat, ox: CGFloat, oy: CGFloat) {
        let pv = store.pvMoves
        guard !pv.isEmpty else { return }
        for (i, move) in pv.enumerated() where !move.isPass {
            let p = center(x: move.x, y: move.y, cell: cell, ox: ox, oy: oy)
            let text = Text("\(i + 1)")
                .font(.system(size: cell * 0.46, weight: .bold))
                .foregroundColor(move.color == .black ? .white : .black)
            context.draw(text, at: p)
        }
    }

    private func center(x: Int, y: Int, cell: CGFloat, ox: CGFloat, oy: CGFloat) -> CGPoint {
        CGPoint(x: ox + cell * CGFloat(x), y: oy + cell * CGFloat(y))
    }
}

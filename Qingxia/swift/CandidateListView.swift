import SwiftUI

enum ReviewStyle {
    static func rank(_ index: Int) -> Color {
        index == 0 ? Color(red: 0.01, green: 0.43, blue: 0.34) : Color(red: 0.10, green: 0.32, blue: 0.62)
    }
    static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", $0 * 100) } ?? "—"
    }
    static func score(_ value: Double?) -> String {
        value.map { String(format: "%+.1f", $0) } ?? "—"
    }
    static func move(_ move: GoMove?, size: Int) -> String {
        guard let move else { return "起点" }
        let point = move.isPass ? "虚手" : GoCoords.kataGo(x: move.x, y: move.y, size: size)
        return (move.color == .black ? "黑 " : "白 ") + point
    }
}

struct CandidateListView: View {
    @ObservedObject var store: GameStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.candidates.isEmpty {
                Label(store.isAnalyzing ? "搜索中，等待候选手" : "分析当前局面以查看候选手", systemImage: "scope")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical)
            } else {
                Text("候选手 · 黑方视角 · 点按预览变化")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(store.candidates.prefix(10).enumerated()), id: \.offset) { index, info in
                    let selected = store.selectedCandidate?.move == info.move
                    Button { store.select(selected ? nil : info) } label: {
                        HStack(spacing: 9) {
                            Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                                .frame(width: 24, height: 24).background(ReviewStyle.rank(index), in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(info.move.lowercased() == "pass" ? "虚手" : info.move).bold()
                                    Spacer(minLength: 0)
                                    Text(ReviewStyle.percent(info.winrate))
                                    Text(ReviewStyle.score(info.scoreLead) + " 目")
                                }.font(.subheadline)
                                Text("访问 \(info.visits ?? 0) · 先验 \(ReviewStyle.percent(info.prior)) · LCB \(ReviewStyle.percent(info.lcb))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        }
                        .monospacedDigit().padding(9).frame(maxWidth: .infinity, minHeight: 48)
                        .background(selected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

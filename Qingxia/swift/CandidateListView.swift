import SwiftUI

struct CandidateListView: View {
    @ObservedObject var store: GameStore

    var body: some View {
        List {
            if store.candidates.isEmpty {
                Section {
                    HStack {
                        ProgressView()
                        Text("引擎正在思考…")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section(header: Text("候选手 · Top \(store.candidates.count)")) {
                    ForEach(Array(store.candidates.enumerated()), id: \.offset) { index, info in
                        Button {
                            store.select(info)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18, alignment: .trailing)

                                Text(info.move.uppercased())
                                    .font(.headline.monospaced())
                                    .frame(width: 58, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("胜率 \(percent(info.winrate))")
                                        .font(.subheadline)
                                    Text("目差 \(score(info.scoreLead)) · LCB \(percent(info.lcb))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text(visits(info.visits))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(
                            store.selectedCandidate?.move == info.move
                                ? Color.accentColor.opacity(0.16)
                                : Color.clear
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f%%", value * 100)
    }

    private func score(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%+.1f", value)
    }

    private func visits(_ value: Int64?) -> String {
        guard let value else { return "—" }
        if value >= 1000 { return String(format: "%.1fk", Double(value) / 1000) }
        return "\(value)"
    }
}

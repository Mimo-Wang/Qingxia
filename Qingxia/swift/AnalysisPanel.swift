import SwiftUI
import Charts

struct AnalysisPanel: View {
    @ObservedObject var store: GameStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("当前局面") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(store.isEngineReady ? "引擎就绪" : "引擎启动中",
                                  systemImage: store.isEngineReady ? "checkmark.circle.fill" : "hourglass")
                                .foregroundStyle(store.isEngineReady ? .green : .orange)
                            Spacer()
                            if store.currentResponse?.isDuringSearch == true {
                                Text("搜索中").font(.caption).foregroundStyle(.secondary)
                            }
                        }

                        if let root = store.currentRoot {
                            HStack(spacing: 20) {
                                Metric(title: "胜率", value: percent(root.winrate))
                                Metric(title: "目差", value: score(root.scoreLead))
                                Metric(title: "访问数", value: visits(root.visits))
                            }
                            Text("行棋方：\(root.currentPlayer ?? "—")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("等待分析结果…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if let error = store.engineError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("胜率曲线（黑方视角）") {
                    if store.winratePoints.isEmpty {
                        Text("整盘分析后显示曲线")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    } else {
                        Chart(store.winratePoints) { point in
                            LineMark(
                                x: .value("手数", point.turn),
                                y: .value("黑胜率", point.black)
                            )
                            PointMark(
                                x: .value("手数", point.turn),
                                y: .value("黑胜率", point.black)
                            )
                            .symbolSize(16)
                        }
                        .chartYScale(domain: 0...1)
                        .chartYAxis {
                            AxisMarks(values: [0, 0.25, 0.5, 0.75, 1]) { value in
                                AxisValueLabel {
                                    if let double = value.as(Double.self) {
                                        Text("\(Int(double * 100))%")
                                    }
                                }
                            }
                        }
                        .frame(height: 150)
                    }
                }

                GroupBox("引擎日志") {
                    ScrollView(.vertical) {
                        Text(store.logs.suffix(30).joined(separator: "\n"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 120)
                }
            }
            .padding()
        }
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

private struct Metric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
        }
    }
}

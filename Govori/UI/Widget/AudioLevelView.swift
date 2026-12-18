import SwiftUI

struct AudioLevelView: View {
    let levels: [Float]
    var sensitivity: CGFloat = 20
    /// Stretch the bars across all the available width (newest on the right) instead of using one bar per level.
    var fillWidth = false

    private let barWidth: CGFloat = 4
    private let barSpacing: CGFloat = 2

    var body: some View {
        Group {
            if fillWidth {
                GeometryReader { proxy in
                    bars(for: fittedLevels(width: proxy.size.width))
                        .frame(width: proxy.size.width, height: 20, alignment: .trailing)
                }
                .frame(height: 20)
            } else {
                // Fixed-size display (Settings): the newest 30 levels, regardless of how much history exists.
                bars(for: Array(levels.suffix(30)))
            }
        }
        .frame(height: 20, alignment: .center)
        .animation(.easeOut(duration: 0.08), value: levels.map { Int($0 * 1000) })
    }

    private func bars(for levels: [Float]) -> some View {
        HStack(spacing: barSpacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                let normalized = min(CGFloat(level) * sensitivity, 1.0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(barColor(normalized: normalized))
                    .frame(width: barWidth, height: max(2, 2 + normalized * 18))
            }
        }
    }

    /// The newest levels that fit `width`, padded with silence at the start so the row is always full.
    private func fittedLevels(width: CGFloat) -> [Float] {
        let count = max(1, Int((width + barSpacing) / (barWidth + barSpacing)))
        let recent = Array(levels.suffix(count))
        return Array(repeating: 0, count: count - recent.count) + recent
    }

    private func barColor(normalized: CGFloat) -> Color {
        if normalized < 0.4 { return .green }
        if normalized < 0.7 { return .yellow }
        return .red
    }
}

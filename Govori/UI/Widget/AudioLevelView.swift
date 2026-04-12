import SwiftUI

struct AudioLevelView: View {
    let levels: [Float]
    var sensitivity: CGFloat = 20

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                let normalized = min(CGFloat(level) * sensitivity, 1.0)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(barColor(normalized: normalized))
                    .frame(width: 4, height: max(2, 2 + normalized * 18))
            }
        }
        .frame(height: 20, alignment: .center)
        .animation(.easeOut(duration: 0.08), value: levels.map { Int($0 * 1000) })
    }

    private func barColor(normalized: CGFloat) -> Color {
        if normalized < 0.4 { return .green }
        if normalized < 0.7 { return .yellow }
        return .red
    }
}

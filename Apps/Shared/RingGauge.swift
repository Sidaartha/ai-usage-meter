import SwiftUI
import WidgetKit

struct RingGauge: View {
    var percent: Int
    var lineWidth: CGFloat
    var colors: [Color]
    var track: Color

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let gradient = LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            Circle()
                .stroke(track, style: StrokeStyle(lineWidth: lineWidth))
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100)
                .stroke(
                    renderingMode == .vibrant ? AnyShapeStyle(Color.primary) : AnyShapeStyle(gradient),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
    }
}

struct UsageBar: View {
    var percent: Int
    var color: Color
    var track: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat(min(100, max(0, percent))) / 100)
            }
        }
        .frame(height: 6)
    }
}

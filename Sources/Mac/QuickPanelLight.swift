#if os(macOS)
import SwiftUI

/// スキャンの光と同じ色
enum QuickPanelPalette {
    static let colors: [Color] = [.cyan, .blue, .purple, .pink, .cyan]
    static let line = LinearGradient(colors: [.cyan, .blue, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// パネルの下地。ガラスの上に、ゆっくり流れる色と、縁を回る光を重ねる。
/// 読み取りと翻訳の間は明るく動き、訳し終えるとふっと落ち着く
struct QuickPanelBackdrop: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: QuickPanelGlass.radius, style: .continuous)
        ZStack {
            QuickPanelGlass()
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !active || reduceMotion)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    aurora(time).opacity(active ? 0.34 : 0.16)
                    rim(shape, angle: .degrees(time.truncatingRemainder(dividingBy: 3) / 3 * 360))
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.9), value: active)
    }

    private func rim(_ shape: RoundedRectangle, angle: Angle) -> some View {
        let gradient = AngularGradient(colors: QuickPanelPalette.colors, center: .center, angle: angle)
        return ZStack {
            shape.strokeBorder(gradient, lineWidth: 14)
                .blur(radius: 12)
                .opacity(active ? 0.75 : 0.18)
            shape.strokeBorder(gradient, lineWidth: 1.5)
                .opacity(active ? 1 : 0.45)
        }
    }

    private func aurora(_ time: TimeInterval) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let drift = size.width * 0.12
            ZStack {
                blob(.cyan, size, x: 0.1, y: 0, dx: sin(time * 0.9) * drift, dy: cos(time * 0.7) * 14)
                blob(.purple, size, x: 0.9, y: 0.05, dx: cos(time * 0.8) * drift, dy: sin(time * 0.6) * 18)
                blob(.pink, size, x: 0.75, y: 1.05, dx: sin(time * 0.6 + 2) * drift, dy: cos(time * 0.9) * 12)
            }
        }
        .blur(radius: 46)
    }

    private func blob(_ color: Color, _ size: CGSize, x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat) -> some View {
        Ellipse()
            .fill(color)
            .frame(width: size.width * 0.5, height: min(150, size.height * 0.6))
            .position(x: size.width * x + dx, y: size.height * y + dy)
    }
}

/// 訳文が届くまでの場所取り。行の形をした帯の上を光が流れる
struct QuickPanelSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.3) / 1.3
            let band = LinearGradient(
                stops: [
                    .init(color: .primary.opacity(0.07), location: 0),
                    .init(color: .cyan.opacity(0.5), location: 0.4),
                    .init(color: .purple.opacity(0.5), location: 0.6),
                    .init(color: .primary.opacity(0.07), location: 1),
                ],
                startPoint: UnitPoint(x: phase * 3 - 1.6, y: 0), endPoint: UnitPoint(x: phase * 3 - 0.4, y: 0.3))
            VStack(alignment: .leading, spacing: 12) {
                ForEach([1.0, 0.92, 0.6], id: \.self) { width in
                    Capsule().fill(band)
                        .frame(height: 12)
                        .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in (length - 44) * width }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel("画面の文章を読み取っています")
    }
}

/// 操作の行に並べる丸いボタン
struct QuickPanelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering(configuration: configuration)
    }

    private struct Hovering: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(.primary.opacity(hovering ? 0.1 : 0), in: .circle)
                .contentShape(.circle)
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .opacity(isEnabled ? 1 : 0.35)
                .animation(.snappy(duration: 0.18), value: hovering)
                .animation(.snappy(duration: 0.18), value: configuration.isPressed)
                .onHover { hovering = $0 && isEnabled }
        }
    }
}

/// いちばん使う「コピー」のボタン
struct QuickPanelCopyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(LinearGradient(colors: [.blue, .purple], startPoint: .leading, endPoint: .trailing), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5) }
            .shadow(color: .purple.opacity(isEnabled ? 0.35 : 0), radius: 8, y: 2)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
#endif

import SwiftUI

/// 訳文を載せる、色ガラスの台。縁ほど色が濃く、文字の下へ向かってなだらかに曇る。
/// 色はアプリのアイコンと同じ、原文の青から訳文の桃色への移ろい
struct TranslationSlab: View {
    static let radius: CGFloat = 26
    /// 翻訳中。縁を光が回る
    let active: Bool
    @AppStorage(GlassStyle.defaultsKey) private var style = GlassStyle.color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let dark = colorScheme == .dark
        Group {
            switch style {
            case .color: colored(shape, dark: dark)
            case .clear: flat(shape, dark: dark)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 色の付かない平たいガラス。翻訳中だけ縁を光が回る
    private func flat(_ shape: RoundedRectangle, dark: Bool) -> some View {
        #if os(macOS)
        // 地が一色で、システムのガラスでは曲がって見えるものがない。縁の丸みと光を自分で描く
        GlassPane(dark: dark)
            .overlay {
                SlabGlint(active: active && !reduceMotion, resting: 0, moving: dark ? 0.35 : 0.5)
                    .clipShape(GlassPane.shape)
            }
        #else
        Group {
            let wash = Color.white.opacity(reduceTransparency ? (dark ? 0.06 : 0.9) : (dark ? 0.06 : 0.02))
            if #available(iOS 26, *), !reduceTransparency {
                // 縁で後ろの色が曲がって見える
                shape.fill(wash).glassEffect(.clear, in: shape)
                    // ライトのガラスは白く濁る。後ろは文字のない地なので、大きく薄めてよい
                    .opacity(dark ? 1 : 0.6)
            } else {
                shape.fill(wash)
            }
        }
        .overlay {
            SlabGlint(active: active && !reduceMotion, resting: 0, moving: dark ? 0.35 : 0.5)
        }
        .overlay { FlatGlassRim(radius: Self.radius) }
        #endif
    }

    private func colored(_ shape: RoundedRectangle, dark: Bool) -> some View {
        shape
            .fill(dark ? Color(red: 0.085, green: 0.095, blue: 0.145) : Color(red: 0.988, green: 0.988, blue: 1))
            // 影は台の形だけから作る (中の文章が動いても描き直さない)
            .shadow(color: Self.violet.opacity(dark ? 0.3 : 0.2), radius: 12, y: 3)
            .overlay {
                SlabGlint(active: active && !reduceMotion, resting: dark ? 0.5 : 0.62, moving: dark ? 0.85 : 1)
            }
            .overlay {
                // 上から当たる光
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(dark ? 0.45 : 0.95), .white.opacity(dark ? 0.08 : 0.3), .white.opacity(dark ? 0.3 : 0.8)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
    }

    static let violet = Color(cgColor: colors[2])

    /// アイコンの色 (水色 → 青 → 紫 → 桃 → 橙)
    static let colors: [CGColor] = [
        CGColor(srgbRed: 0.40, green: 0.85, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 0.46, green: 0.58, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 0.68, green: 0.52, blue: 1.00, alpha: 1),
        CGColor(srgbRed: 1.00, green: 0.50, blue: 0.76, alpha: 1),
        CGColor(srgbRed: 1.00, green: 0.71, blue: 0.54, alpha: 1),
    ]

    /// 原文の側の地の色
    static func canvas(dark: Bool) -> Color {
        dark ? Color(red: 0.067, green: 0.075, blue: 0.11) : Color(red: 0.968, green: 0.973, blue: 0.988)
    }

    private static let mask = EdgeMask(radius: radius, feather: 52)
    /// 縁でいちばん濃く、内側へなだらかに消える
    private static let edge = mask.softImage { inside in
        let t = min(1, inside / 52)
        return 0.9 * pow(1 - t, 2)
    }

    @MainActor
    fileprivate static func makeGlint() -> EdgeGlint {
        let glint = EdgeGlint(mask: mask, edge: edge, aura: .diagonal)
        glint.setColors(aura: colors, tail: (colors[0], colors[2], colors[3]))
        return glint
    }
}

#if os(macOS)
private struct SlabGlint: NSViewRepresentable {
    let active: Bool
    /// 縁の色の濃さ (落ち着いているときと、翻訳中)
    let resting: Float
    let moving: Float

    func makeNSView(context: Context) -> GlintView { GlintView() }

    func updateNSView(_ view: GlintView, context: Context) {
        view.glint.setOpacity(resting: resting, active: moving)
        view.glint.active = active
    }

    final class GlintView: NSView {
        let glint = TranslationSlab.makeGlint()

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = glint.root
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            glint.layout(in: bounds)
        }
    }
}
#else
private struct SlabGlint: UIViewRepresentable {
    let active: Bool
    /// 縁の色の濃さ (落ち着いているときと、翻訳中)
    let resting: Float
    let moving: Float

    func makeUIView(context: Context) -> GlintView { GlintView() }

    func updateUIView(_ view: GlintView, context: Context) {
        view.glint.setOpacity(resting: resting, active: moving)
        view.glint.active = active
    }

    final class GlintView: UIView {
        let glint = TranslationSlab.makeGlint()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            layer.addSublayer(glint.root)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glint.root.frame = bounds
            CATransaction.commit()
            glint.layout(in: bounds)
        }
    }
}
#endif

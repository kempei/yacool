#if os(macOS)
import AppKit
import SwiftUI

/// パネルの下地になる、丸みのある色ガラスの台。
/// 縁は後ろがそのまま見えるほど透明で、文字の下へ向かってなだらかに曇る。
/// 縁には、読んでいるアプリの色を基準にした虹色 (tint) が差す
struct QuickPanelGlass: View {
    static let radius: CGFloat = 28
    /// 縁から、この幅をかけて曇っていく
    static let feather: CGFloat = 34
    /// 読み取り・翻訳の途中。縁を光が回る
    let active: Bool
    let tint: QuickPanelTint
    let style: GlassStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        switch style {
        case .color: colored(shape)
        case .clear: flat(shape)
        }
    }

    /// 全体が同じ濃さで曇る、色の付かない平たいガラス。翻訳中だけ縁を光が回る
    private func flat(_ shape: RoundedRectangle) -> some View {
        // ダークでは、後ろが明るくても文字を読めるように暗さを足す。
        // ライトではガラスだけで十分に明るいので何も足さない (塗りはマウスを受けるため)
        let wash = colorScheme == .dark ? Color.black.opacity(0.34) : .white.opacity(0.02)
        return ZStack {
            // ガラスを薄めて後ろをそのまま見せると、後ろの文字が訳文と混ざって読みにくい。色だけを透けさせる
            if #available(macOS 26.0, *) {
                shape.fill(wash).glassEffect(.clear, in: shape)
            } else {
                QuickPanelFrost(flat: true)
                shape.fill(wash)
            }
            FlatGlassRim(radius: Self.radius)
            QuickPanelGlint(active: active && !reduceMotion, tint: tint, resting: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func colored(_ shape: RoundedRectangle) -> some View {
        ZStack {
            base(shape)
            QuickPanelFrost()
            // 曇りに明るさ (ダークでは暗さ) を足して、後ろの色がくすまず、文字も読めるようにする
            Image(nsImage: QuickPanelFrost.mask)
                .resizable(capInsets: EdgeInsets(QuickPanelFrost.mask.capInsets), resizingMode: .stretch)
                .renderingMode(.template)
                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.2) : .white.opacity(0.32))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            rim(shape).allowsHitTesting(false)
            QuickPanelGlint(active: active && !reduceMotion, tint: tint)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func base(_ shape: RoundedRectangle) -> some View {
        let color = Color(nsColor: tint.main)
        if #available(macOS 26.0, *) {
            // 塗りはマウスを受けるため
            shape.fill(color.opacity(0.04))
                .glassEffect(.clear, in: shape)
        } else {
            shape.fill(color.opacity(0.16))
        }
    }

    /// 上から当たる光
    private func rim(_ shape: RoundedRectangle) -> some View {
        let dark = colorScheme == .dark
        return ZStack {
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(dark ? 0.75 : 1), location: 0),
                        .init(color: .white.opacity(dark ? 0.15 : 0.35), location: 0.45),
                        .init(color: .white.opacity(dark ? 0.5 : 0.9), location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.5)
            shape.strokeBorder(.black.opacity(dark ? 0.4 : 0.12), lineWidth: 0.5)
        }
        .clipShape(shape)
    }
}

private extension EdgeInsets {
    init(_ insets: NSEdgeInsets) {
        self.init(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
}

/// 文字の下の曇りガラス。縁では消えていて、内側ほど濃い
private struct QuickPanelFrost: NSViewRepresentable {
    /// 縁まで同じ濃さで曇らせる
    var flat = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = flat ? .hudWindow : .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = flat ? Self.flatMask : Self.mask
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    static let edge = EdgeMask(radius: QuickPanelGlass.radius, feather: QuickPanelGlass.feather)

    /// 角の丸い四角の縁から内側へ濃くなる、伸び縮みできる画像
    static let mask = stretchable { inside in
        let t = min(1, inside / QuickPanelGlass.feather)
        return t * t * (3 - 2 * t)
    }

    /// 角の丸い四角の中をすべて塗った画像
    static let flatMask = stretchable { min(1, $0 * EdgeMask.scale) }

    private static func stretchable(_ opacity: (CGFloat) -> CGFloat) -> NSImage {
        let image = NSImage(cgImage: edge.image(opacity), size: NSSize(width: edge.side, height: edge.side))
        image.capInsets = NSEdgeInsets(top: edge.cap, left: edge.cap, bottom: edge.cap, right: edge.cap)
        image.resizingMode = .stretch
        return image
    }
}

/// 縁にたまる虹色と、そこを回る照り返し
private struct QuickPanelGlint: NSViewRepresentable {
    let active: Bool
    let tint: QuickPanelTint
    /// 落ち着いているときの色の濃さ
    var resting: Float = 0.75

    func makeNSView(context: Context) -> GlintView { GlintView() }

    func updateNSView(_ view: GlintView, context: Context) {
        view.tint = tint
        view.glint.setOpacity(resting: resting, active: resting == 0 ? 0.35 : 0.95)
        view.glint.active = active
    }

    final class GlintView: NSView {
        /// 縁でいちばん濃く、内側へなだらかに消える
        private static let edge = QuickPanelFrost.edge.image { inside in
            let t = min(1, inside / 30)
            return 0.9 * pow(1 - t, 2.2)
        }

        let glint = EdgeGlint(mask: QuickPanelFrost.edge, edge: edge, aura: .around)

        var tint = QuickPanelTint.plain {
            didSet { if tint != oldValue { recolor() } }
        }

        private func recolor() {
            let colors = tint.spectrum.map(\.cgColor)
            glint.setColors(aura: colors, tail: (colors[6], colors[0], colors[2]))
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = glint.root
            wantsLayer = true
            recolor()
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

/// 台が落とす影。ガラス越しに見える後ろを暗くしないよう、外側だけに描く。
/// 大きさは、ガラスより QuickPanelLayout.margin だけ広くして置く
struct QuickPanelShadow: NSViewRepresentable {
    /// せり上がると、影は台から離れて柔らかくなる
    let raised: Bool

    func makeNSView(context: Context) -> ShadowView { ShadowView() }

    func updateNSView(_ view: ShadowView, context: Context) { view.raised = raised }

    final class ShadowView: NSView {
        /// 遠くへ落ちる柔らかい影と、台のすぐ下の濃い影
        private let ambient = CALayer()
        private let contact = CALayer()
        private let outside = CAShapeLayer()
        private var laidOut: CGSize = .zero

        var raised = false {
            didSet {
                guard raised != oldValue else { return }
                CATransaction.begin()
                CATransaction.setAnimationDuration(raised ? 0.4 : 0.15)
                apply()
                CATransaction.commit()
            }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            let root = CALayer()
            layer = root
            wantsLayer = true
            for shadow in [ambient, contact] {
                shadow.shadowColor = NSColor.black.cgColor
                root.addSublayer(shadow)
            }
            contact.shadowOpacity = 0.2
            contact.shadowRadius = 2.5
            contact.shadowOffset = CGSize(width: 0, height: -1.5)
            outside.fillRule = .evenOdd
            root.mask = outside
            apply()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func apply() {
            ambient.shadowOpacity = raised ? 0.3 : 0.15
            ambient.shadowRadius = raised ? 12 : 3
            ambient.shadowOffset = CGSize(width: 0, height: raised ? -8 : -1)
        }

        override func layout() {
            super.layout()
            guard bounds.size != laidOut else { return }
            laidOut = bounds.size
            let card = bounds.insetBy(dx: QuickPanelLayout.margin, dy: QuickPanelLayout.margin)
            guard card.width > 0, card.height > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let path = RoundedRectangle(cornerRadius: QuickPanelGlass.radius, style: .continuous).path(in: card).cgPath
            for shadow in [ambient, contact] {
                shadow.frame = bounds
                shadow.shadowPath = path
            }
            let ring = CGMutablePath()
            ring.addRect(bounds)
            ring.addPath(path)
            outside.frame = bounds
            outside.path = ring
            CATransaction.commit()
        }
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
                    .init(color: .primary.opacity(0.22), location: 0.5),
                    .init(color: .primary.opacity(0.07), location: 1),
                ],
                startPoint: UnitPoint(x: phase * 3 - 1.6, y: 0), endPoint: UnitPoint(x: phase * 3 - 0.4, y: 0.3))
            VStack(alignment: .leading, spacing: 12) {
                ForEach([1.0, 0.92, 0.6], id: \.self) { width in
                    // 幅は与えられた分の中で決める (入れ物の幅から決めると、パネルを押し広げてしまう)
                    GeometryReader { proxy in
                        Capsule().fill(band).frame(width: proxy.size.width * width)
                    }
                    .frame(height: 12)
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
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(.primary.opacity(0.85), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
#endif

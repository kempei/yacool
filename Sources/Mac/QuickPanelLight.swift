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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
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
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.mask
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// 角の丸い四角の縁から内側へ濃くなる、伸び縮みできる画像
    static let mask: NSImage = {
        let image = NSImage(cgImage: slice { inside in
            let t = min(1, inside / QuickPanelGlass.feather)
            return t * t * (3 - 2 * t)
        }, size: NSSize(width: side, height: side))
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }()

    private static let cap = max(QuickPanelGlass.radius, QuickPanelGlass.feather)
    private static let side = cap * 2 + 2
    static let scale: CGFloat = 2
    /// 画像の伸ばしてよい真ん中 (全体に対する割合)
    static let center = CGRect(x: cap / side, y: cap / side, width: 2 / side, height: 2 / side)

    /// 縁からの距離で濃さ (0〜1) を決めた、角の丸い四角の画像
    static func slice(_ opacity: (CGFloat) -> CGFloat) -> CGImage {
        let radius = QuickPanelGlass.radius
        let pixels = Int(side * scale)
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<pixels {
            for x in 0..<pixels {
                // 中心から見た、縁までの距離
                let dx = abs((CGFloat(x) + 0.5) / scale - side / 2) - (side / 2 - radius)
                let dy = abs((CGFloat(y) + 0.5) / scale - side / 2) - (side / 2 - radius)
                let inside = radius - hypot(max(dx, 0), max(dy, 0)) - min(max(dx, dy), 0)
                let alpha = UInt8(255 * min(1, max(0, opacity(max(0, inside)))))
                for channel in 0..<4 { data[(y * pixels + x) * 4 + channel] = alpha }
            }
        }
        return context.makeImage()!
    }
}

/// 縁にたまる虹色と、そこを回る照り返し。Core Animation に任せて、画面の合成側だけで動かす。
/// (SwiftUI の TimelineView で描くと、円錐のグラデーションを毎フレーム CPU で塗ることになり、
/// 翻訳中のスクロールがカクつく)
private struct QuickPanelGlint: NSViewRepresentable {
    let active: Bool
    let tint: QuickPanelTint

    func makeNSView(context: Context) -> GlintView { GlintView() }

    func updateNSView(_ view: GlintView, context: Context) {
        view.tint = tint
        view.active = active
    }

    final class GlintView: NSView {
        private let holder = CALayer()
        private let aura = CAGradientLayer()
        private let light = CAGradientLayer()
        private let edge = CALayer()
        private var laidOut: CGSize = .zero

        /// 縁でいちばん濃く、内側へなだらかに消える
        private static let edgeMask = QuickPanelFrost.slice { inside in
            let t = min(1, inside / 30)
            return 0.9 * pow(1 - t, 2.2)
        }

        /// 落ち着いたら、後ろの色が主役になる濃さまで引く
        private static let auraActive: Float = 0.95
        private static let auraResting: Float = 0.75

        var tint = QuickPanelTint.plain {
            didSet { if tint != oldValue { recolor() } }
        }

        /// 色の尾を引いて、先が白く光る
        private func recolor() {
            let clear = tint.main.withAlphaComponent(0)
            let colors = tint.spectrum
            aura.colors = colors.map(\.cgColor)
            light.colors = [clear, colors[6], colors[0], colors[2], .white, clear, clear, colors[2], colors[0], .white, clear].map(\.cgColor)
        }

        var active = false {
            didSet {
                guard active != oldValue else { return }
                if active { spin() }
                CATransaction.begin()
                CATransaction.setAnimationDuration(active ? 0.3 : 0.7)
                CATransaction.setCompletionBlock { [weak self] in
                    MainActor.assumeIsolated {
                        // 消えたら止める (動かし続けると電力を使うため)
                        if let self, !self.active { self.light.removeAllAnimations() }
                    }
                }
                light.opacity = active ? 1 : 0
                aura.opacity = active ? Self.auraActive : Self.auraResting
                CATransaction.commit()
            }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            let root = CALayer()
            layer = root
            wantsLayer = true
            root.cornerRadius = QuickPanelGlass.radius
            root.cornerCurve = .continuous
            root.masksToBounds = true
            for gradient in [aura, light] {
                gradient.type = .conic
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 0.5)
            }
            light.locations = [0, 0.08, 0.15, 0.21, 0.25, 0.29, 0.55, 0.65, 0.71, 0.75, 0.79]
            recolor()
            edge.contents = Self.edgeMask
            edge.contentsScale = QuickPanelFrost.scale
            edge.contentsCenter = QuickPanelFrost.center
            aura.opacity = Self.auraResting
            light.opacity = 0
            holder.addSublayer(aura)
            holder.addSublayer(light)
            holder.mask = edge
            root.addSublayer(holder)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let size = bounds.size
            guard size != laidOut, size.width > 0, size.height > 0 else { return }
            laidOut = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            holder.frame = bounds
            edge.frame = bounds
            // 回しても角まで届く大きさの正方形
            let side = hypot(size.width, size.height)
            for gradient in [aura, light] {
                gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
            }
            CATransaction.commit()
        }

        private func spin() {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 2.6
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            light.add(spin, forKey: "spin")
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

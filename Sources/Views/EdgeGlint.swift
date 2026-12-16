import QuartzCore
import SwiftUI

/// 角の丸い四角の、縁からの距離だけで濃さが決まる画像。伸ばしても縁の幅は変わらない
struct EdgeMask {
    let radius: CGFloat
    /// 縁からこの幅までは伸ばさない
    let cap: CGFloat
    static let scale: CGFloat = 2

    init(radius: CGFloat, feather: CGFloat) {
        self.radius = radius
        cap = max(radius, feather)
    }

    var side: CGFloat { cap * 2 + 2 }
    /// 画像の伸ばしてよい真ん中 (全体に対する割合)
    var center: CGRect { CGRect(x: cap / side, y: cap / side, width: 2 / side, height: 2 / side) }

    /// 縁からの距離で濃さ (0〜1) を決めた画像
    func image(_ opacity: (CGFloat) -> CGFloat) -> CGImage {
        draw { dx, dy in
            opacity(max(0, radius - hypot(max(dx, 0), max(dy, 0)) - min(max(dx, dy), 0)))
        }
    }

    /// 縦と横の縁の色をなめらかに重ねた画像。幅の広いぼかしでも、内側の角が四角く見えない
    func softImage(_ opacity: (CGFloat) -> CGFloat) -> CGImage {
        draw { dx, dy in
            let inside = radius - hypot(max(dx, 0), max(dy, 0)) - min(max(dx, dy), 0)
            let corner = min(1, max(0, inside * Self.scale + 0.5))
            return corner * (1 - (1 - opacity(max(0, radius - dx))) * (1 - opacity(max(0, radius - dy))))
        }
    }

    /// dx・dy は、角の丸みの中心から外側への距離
    private func draw(_ opacity: (_ dx: CGFloat, _ dy: CGFloat) -> CGFloat) -> CGImage {
        let scale = Self.scale
        let pixels = Int(side * scale)
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<pixels {
            for x in 0..<pixels {
                let dx = abs((CGFloat(x) + 0.5) / scale - side / 2) - (side / 2 - radius)
                let dy = abs((CGFloat(y) + 0.5) / scale - side / 2) - (side / 2 - radius)
                let alpha = UInt8(255 * min(1, max(0, opacity(dx, dy))))
                for channel in 0..<4 { data[(y * pixels + x) * 4 + channel] = alpha }
            }
        }
        return context.makeImage()!
    }
}

/// 縁にたまる色と、そこを回る照り返し。Core Animation に任せて、画面の合成側だけで動かす。
/// (SwiftUI の TimelineView で描くと、円錐のグラデーションを毎フレーム CPU で塗ることになり、
/// 翻訳中のスクロールがカクつく)
@MainActor
final class EdgeGlint {
    /// 縁にたまる色の付け方
    enum Aura {
        /// 縁を一周する
        case around
        /// 左上から右下へ移ろう
        case diagonal
    }

    let root = CALayer()
    private let holder = CALayer()
    private let aura = CAGradientLayer()
    private let light = CAGradientLayer()
    private let edge = CALayer()
    private let style: Aura
    private var laidOut: CGSize = .zero

    init(mask: EdgeMask, edge image: CGImage, aura style: Aura) {
        self.style = style
        root.cornerRadius = mask.radius
        root.cornerCurve = .continuous
        root.masksToBounds = true
        light.type = .conic
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.locations = [0, 0.08, 0.15, 0.21, 0.25, 0.29, 0.55, 0.65, 0.71, 0.75, 0.79]
        switch style {
        case .around:
            aura.type = .conic
            aura.startPoint = light.startPoint
            aura.endPoint = light.endPoint
        case .diagonal:
            #if os(macOS)
            aura.startPoint = CGPoint(x: 0.1, y: 1)
            aura.endPoint = CGPoint(x: 0.9, y: 0)
            #else
            aura.startPoint = CGPoint(x: 0.1, y: 0)
            aura.endPoint = CGPoint(x: 0.9, y: 1)
            #endif
        }
        edge.contents = image
        edge.contentsScale = EdgeMask.scale
        edge.contentsCenter = mask.center
        aura.opacity = restingOpacity
        light.opacity = 0
        holder.addSublayer(aura)
        holder.addSublayer(light)
        holder.mask = edge
        root.addSublayer(holder)
    }

    /// 落ち着いているときと、動いているときの色の濃さ
    private(set) var restingOpacity: Float = 0.75
    private(set) var activeOpacity: Float = 0.95

    func setOpacity(resting: Float, active: Float) {
        guard resting != restingOpacity || active != activeOpacity else { return }
        restingOpacity = resting
        activeOpacity = active
        aura.opacity = self.active ? active : resting
    }

    /// 回る光は、色の尾を引いて、先が白く光る
    func setColors(aura colors: [CGColor], tail: (CGColor, CGColor, CGColor)) {
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let clear = tail.1.copy(alpha: 0)!
        aura.colors = colors
        light.colors = [clear, tail.0, tail.1, tail.2, white, clear, clear, tail.2, tail.1, white, clear]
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
            aura.opacity = active ? activeOpacity : restingOpacity
            CATransaction.commit()
        }
    }

    func layout(in bounds: CGRect) {
        let size = bounds.size
        guard size != laidOut, size.width > 0, size.height > 0 else { return }
        laidOut = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        holder.frame = bounds
        edge.frame = bounds
        // 回しても角まで届く大きさの正方形
        let side = hypot(size.width, size.height)
        for gradient in style == .around ? [aura, light] : [light] {
            gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        if style == .diagonal { aura.frame = bounds }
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

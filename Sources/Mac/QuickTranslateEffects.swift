#if os(macOS)
import AppKit
import SwiftUI

/// クイック翻訳の読み取りの演出。読み取っている場所をガラスの縁のように光らせ、照り返しを 1 度走らせる。
/// 描くのはクリックを通す透明なウインドウだけで、翻訳はこれを待たずに進む。
@MainActor
final class QuickTranslateEffects {
    private var scanWindow: NSWindow?
    private var scanView: ScanView?

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - 読み取りの光

    /// rect (画面の座標) の縁を光らせ、光の帯を走らせる。finishScan を呼ぶまで続ける
    func startScan(_ rect: CGRect, tint: QuickPanelTint) {
        cancelScan()
        guard rect.width >= 8, rect.height >= 8 else { return }
        let window = Self.overlay(frame: rect.insetBy(dx: -ScanView.margin, dy: -ScanView.margin))
        let view = ScanView(frame: NSRect(origin: .zero, size: window.frame.size))
        view.tint = tint
        window.contentView = view
        window.orderFrontRegardless()
        view.start(sweeps: !reduceMotion)
        scanWindow = window
        scanView = view
    }

    /// いま走っている帯が下まで届いたら消す
    func finishScan() {
        guard let window = scanWindow, let view = scanView else { return }
        scanWindow = nil
        scanView = nil
        view.finish { window.orderOut(nil) }
    }

    private func cancelScan() {
        scanWindow?.orderOut(nil)
        scanWindow = nil
        scanView = nil
    }

    // MARK: - 位置

    /// アクセシビリティの座標 (主画面の左上が原点) を AppKit の座標 (左下が原点) に変える
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func overlay(frame: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.setAccessibilityElement(false)
        return window
    }
}

// MARK: - 光の描画

/// 縁の光と、上から下へ走る帯。翻訳で忙しくても滑らかなように Core Animation だけで動かす
private final class ScanView: NSView {
    static let margin: CGFloat = 28
    private static let sweepDuration: CFTimeInterval = 0.6
    var tint = QuickPanelTint.plain

    private var startedAt: CFTimeInterval = 0
    private var sweeps = false

    func start(sweeps: Bool) {
        self.sweeps = sweeps
        startedAt = CACurrentMediaTime()
        let root = CALayer()
        root.frame = bounds
        layer = root
        wantsLayer = true

        let target = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let radius = min(16, target.height / 4)
        root.addSublayer(edgeShadow(target, radius: radius))
        root.addSublayer(border(target, radius: radius, width: 1.5))
        if sweeps { root.addSublayer(sweep(target, radius: radius)) }

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.12
        root.add(fade, forKey: "in")
    }

    /// いまの帯が下まで届いてから消す
    func finish(_ done: @escaping @MainActor () -> Void) {
        var wait = 0.25
        if sweeps {
            let elapsed = CACurrentMediaTime() - startedAt
            wait = Self.sweepDuration - elapsed.truncatingRemainder(dividingBy: Self.sweepDuration)
        }
        // 帯が届く少し前から消し始める
        let delay = max(0, wait - 0.12)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            self.fadeOut()
            try? await Task.sleep(for: .seconds(0.27))
            done()
        }
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            animator().alphaValue = 0
        }
    }

    /// ガラスの縁の、わずかな影 (白い背景でも形がわかるように)
    private func edgeShadow(_ rect: CGRect, radius: CGFloat) -> CALayer {
        let layer = CAShapeLayer()
        layer.frame = bounds
        layer.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer.fillColor = nil
        layer.strokeColor = NSColor.black.withAlphaComponent(0.1).cgColor
        layer.lineWidth = 2.5
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.9
        layer.shadowRadius = 7
        layer.shadowOffset = CGSize(width: 0, height: -3)
        return layer
    }

    /// 縁を回る光
    private func border(_ rect: CGRect, radius: CGFloat, width: CGFloat) -> CALayer {
        let holder = CALayer()
        holder.frame = bounds

        let side = hypot(bounds.width, bounds.height)
        let gradient = CAGradientLayer()
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.colors = tint.spectrum.map(\.cgColor)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        holder.addSublayer(gradient)
        if sweeps {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = -2 * Double.pi
            spin.duration = 2.4
            spin.repeatCount = .infinity
            gradient.add(spin, forKey: "spin")
        }

        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        mask.fillColor = nil
        mask.strokeColor = NSColor.black.cgColor
        mask.lineWidth = width
        holder.mask = mask
        return holder
    }

    private func sweep(_ rect: CGRect, radius: CGFloat) -> CALayer {
        let holder = CALayer()
        holder.frame = rect
        holder.cornerRadius = radius
        holder.masksToBounds = true

        // 下の端が明るい線で、上へ尾を引く (レイヤーの座標は下が 0)
        let height = min(180, max(24, rect.height * 0.5))
        let band = CAGradientLayer()
        band.frame = CGRect(x: 0, y: rect.height, width: rect.width, height: height)
        // 横に虹色が移ろい、縦は尾のほうほど薄い
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [6, 7, 0, 1, 2].map { tint.spectrum[$0].cgColor }
        let tail = CAGradientLayer()
        tail.frame = band.bounds
        tail.startPoint = CGPoint(x: 0.5, y: 1)
        tail.endPoint = CGPoint(x: 0.5, y: 0)
        tail.colors = [0, 0.12, 0.45, 0.95].map { NSColor.black.withAlphaComponent($0).cgColor }
        tail.locations = [0, 0.5, 0.97, 1]
        band.mask = tail
        holder.addSublayer(band)

        let move = CABasicAnimation(keyPath: "position.y")
        move.fromValue = rect.height + height / 2
        move.toValue = -height / 2
        move.duration = Self.sweepDuration
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move.repeatCount = .infinity
        band.add(move, forKey: "sweep")
        return holder
    }
}

#endif

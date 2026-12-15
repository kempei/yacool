#if os(macOS)
import AppKit
import SwiftUI

/// クイック翻訳の演出。読み取っている場所を光でなぞり、そこからパネルを膨らませる (閉じるときは戻す)。
/// 描くのはクリックを通す透明なウインドウだけで、翻訳はこれを待たずに進む。
@MainActor
final class QuickTranslateEffects {
    private var scanWindow: NSWindow?
    private var scanView: ScanView?
    private var dropletWindow: NSWindow?
    /// 途中で次の演出が始まったら、古いほうの後始末をしないための番号
    private var dropletID = 0

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - 読み取りの光

    /// rect (画面の座標) の縁を光らせ、光の帯を走らせる。finishScan を呼ぶまで続ける
    func startScan(_ rect: CGRect) {
        cancelScan()
        guard rect.width >= 8, rect.height >= 8 else { return }
        let window = Self.overlay(frame: rect.insetBy(dx: -ScanView.margin, dy: -ScanView.margin))
        let view = ScanView(frame: NSRect(origin: .zero, size: window.frame.size))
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

    // MARK: - パネルの出入り

    /// origin からガラスのしずくを膨らませ、パネルに変える。中身が見え始めたら shown を呼ぶ
    /// - card: パネルのガラスが落ち着く場所 (ウインドウはそれより広い)
    /// - moving: すでに出ているパネルの場所。渡すと、そこから新しい場所へ飛ばす
    func present(_ panel: NSPanel, card: CGRect, from origin: CGRect?, moving: CGRect? = nil,
                 shown: @escaping @MainActor () -> Void) {
        dropletID += 1
        removeDroplet()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        guard !reduceMotion, let origin, Self.sameScreen(moving ?? origin, card) else {
            fade(panel, to: 1, duration: 0.15)
            shown()
            return
        }
        let id = dropletID
        Task { [weak self] in
            guard let self else { return }
            self.animateDroplet(from: moving ?? Self.seed(in: origin), to: card, duration: 0.42, bounce: 0.18, behind: panel)
            try? await Task.sleep(for: .seconds(0.28))
            guard self.dropletID == id else { return }
            self.fade(panel, to: 1, duration: 0.14)
            shown()
            try? await Task.sleep(for: .seconds(0.14))
            guard self.dropletID == id, let window = self.dropletWindow else { return }
            self.fade(window, to: 0, duration: 0.12)
            try? await Task.sleep(for: .seconds(0.14))
            guard self.dropletID == id else { return }
            self.removeDroplet()
        }
    }

    /// パネルをしずくに戻して origin に吸い込む
    func dismiss(_ panel: NSPanel, card: CGRect, to origin: CGRect?) {
        dropletID += 1
        removeDroplet()
        let id = dropletID
        let flies = !reduceMotion && origin.map { Self.sameScreen($0, card) } == true
        if flies, let origin {
            animateDroplet(from: card, to: Self.seed(in: origin), duration: 0.3, bounce: 0, behind: panel)
        }
        fade(panel, to: 0, duration: flies ? 0.08 : 0.15)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.16))
            guard let self, self.dropletID == id else { return }
            panel.orderOut(nil)
            panel.alphaValue = 1
            guard flies else { return }
            try? await Task.sleep(for: .seconds(0.1))
            guard self.dropletID == id, let window = self.dropletWindow else { return }
            self.fade(window, to: 0, duration: 0.1)
            try? await Task.sleep(for: .seconds(0.12))
            guard self.dropletID == id else { return }
            self.removeDroplet()
        }
    }

    private func animateDroplet(from: CGRect, to: CGRect, duration: Double, bounce: Double, behind panel: NSPanel) {
        let window = Self.overlay(frame: from.union(to).insetBy(dx: -60, dy: -60))
        window.level = panel.level
        // SwiftUI は左上が原点なので、上下を入れ替える
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - window.frame.minX, y: window.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        window.contentView = NSHostingView(rootView: DropletView(
            from: local(from), to: local(to), duration: duration, bounce: bounce))
        // パネルの中身を隠さないように、すぐ後ろに置く
        window.order(.below, relativeTo: panel.windowNumber)
        dropletWindow = window
    }

    private func removeDroplet() {
        dropletWindow?.orderOut(nil)
        dropletWindow = nil
    }

    private func fade(_ window: NSWindow, to alpha: CGFloat, duration: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            window.animator().alphaValue = alpha
        }
    }

    // MARK: - 位置

    /// しずくの出どころ。広い範囲 (ウインドウ全体など) なら中央の小さな丸にする
    static func seed(in rect: CGRect) -> CGRect {
        let width = min(max(rect.width, 24), 220)
        let height = min(max(rect.height, 24), 60)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// アクセシビリティの座標 (主画面の左上が原点) を AppKit の座標 (左下が原点) に変える
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func sameScreen(_ a: CGRect, _ b: CGRect) -> Bool {
        func screen(_ rect: CGRect) -> NSScreen? {
            NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
        }
        guard let first = screen(a) else { return false }
        return first == screen(b)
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
    private static let colors: [NSColor] = [.systemCyan, .systemBlue, .systemPurple, .systemPink, .systemCyan]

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
        root.addSublayer(border(target, radius: radius, width: 10, blur: 12, opacity: 0.55))
        root.addSublayer(border(target, radius: radius, width: 2, blur: 0, opacity: 1))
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

    /// 虹色が縁を回る光。blur があれば外と内ににじませる
    private func border(_ rect: CGRect, radius: CGFloat, width: CGFloat, blur: CGFloat, opacity: Float) -> CALayer {
        let holder = CALayer()
        holder.frame = bounds
        holder.opacity = opacity

        let side = hypot(bounds.width, bounds.height)
        let gradient = CAGradientLayer()
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.colors = Self.colors.map(\.cgColor)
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
        if blur > 0 {
            mask.strokeColor = NSColor.black.withAlphaComponent(0.45).cgColor
            mask.shadowColor = NSColor.black.cgColor
            mask.shadowOpacity = 1
            mask.shadowRadius = blur
            mask.shadowOffset = .zero
        }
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
        band.startPoint = CGPoint(x: 0.5, y: 1)
        band.endPoint = CGPoint(x: 0.5, y: 0)
        band.colors = [
            NSColor.clear.cgColor,
            NSColor.systemBlue.withAlphaComponent(0.12).cgColor,
            NSColor.systemCyan.withAlphaComponent(0.38).cgColor,
            NSColor.white.withAlphaComponent(0.95).cgColor,
        ]
        band.locations = [0, 0.5, 0.98, 1]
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

// MARK: - しずく

/// from から to へ、位置と大きさを少しずらして動くガラスの形
private struct DropletView: View {
    let from: CGRect
    let to: CGRect
    let duration: Double
    let bounce: Double
    @State private var moved = false
    @State private var grown = false

    var body: some View {
        let size = grown ? to.size : from.size
        let center = moved ? CGPoint(x: to.midX, y: to.midY) : CGPoint(x: from.midX, y: from.midY)
        let radius = min(min(size.width, size.height) / 2, grown && to.height > from.height ? QuickPanelGlass.radius : 30)
        QuickPanelGlass(radius: radius)
            .frame(width: size.width, height: size.height)
            .position(center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .onAppear {
                withAnimation(.spring(duration: duration * 0.85, bounce: bounce / 2)) { moved = true }
                withAnimation(.spring(duration: duration, bounce: bounce)) { grown = true }
            }
    }
}

/// クイック翻訳のパネルとしずくに共通の下地
struct QuickPanelGlass: View {
    static let radius: CGFloat = 24
    var radius: CGFloat = Self.radius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            // 後ろの文章が透けても訳文を読めるように、ウインドウの色を重ねる
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.6))
                .glassEffect(.regular, in: shape)
        } else {
            shape.fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        }
    }
}
#endif

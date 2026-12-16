#if os(macOS)
import AppKit

/// 画面の範囲をドラッグで囲んでもらう。
/// 始めた瞬間の画面を止めて見せるので、囲んでいる間に消える文字 (字幕やメニューなど) も選べる。
@MainActor
final class ScreenRegionPicker {
    struct Region {
        /// 画面の座標 (AppKit。左下が原点)
        var rect: CGRect
        var image: CGImage
    }

    private var panels: [RegionPanel] = []
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var completion: ((Region?) -> Void)?

    var isActive: Bool { completion != nil }

    /// - completion: 囲んだ範囲。やめたら nil
    func begin(_ shots: [(screen: NSScreen, image: CGImage)], completion: @escaping (Region?) -> Void) {
        cancel()
        self.completion = completion
        for shot in shots {
            let panel = RegionPanel(screen: shot.screen)
            let view = RegionView(frame: NSRect(origin: .zero, size: shot.screen.frame.size), image: shot.image)
            view.onFinish = { [weak self] rect in
                let frame = shot.screen.frame
                self?.finish(rect.flatMap { rect in
                    Self.crop(shot.image, to: rect, in: frame.size).map {
                        Region(rect: rect.offsetBy(dx: frame.minX, dy: frame.minY), image: $0)
                    }
                })
            }
            panel.contentView = view
            panel.onCancel = { [weak self] in self?.cancel() }
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        // マウスのある画面でキーを受け取る (Esc でやめられるように)
        let mouse = NSEvent.mouseLocation
        let current = panels.first { $0.frame.contains(mouse) } ?? panels.first
        current?.makeKey()
        current?.makeFirstResponder(current?.contentView)
        for panel in panels { (panel.contentView as? RegionView)?.appear() }

        // ほかのアプリや操作スペースに移ったり、画面の構成が変わったりしたらやめる
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.didActivateApplicationNotification)
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification)
        observe(workspace, NSWorkspace.screensDidSleepNotification)
        observe(.default, NSApplication.didChangeScreenParametersNotification)
    }

    func cancel() { finish(nil) }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }))
    }

    private func finish(_ region: Region?) {
        guard let completion else { return }
        self.completion = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        let closing = panels
        panels = []
        for panel in closing {
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().alphaValue = 0
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(0.18))
            closing.forEach { $0.orderOut(nil) }
        }
        NSCursor.arrow.set()
        completion(region)
    }

    /// rect (左下が原点) の部分を、画像から切り出す
    static func crop(_ image: CGImage, to rect: CGRect, in size: CGSize) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = CGSize(width: CGFloat(image.width) / size.width, height: CGFloat(image.height) / size.height)
        let pixels = CGRect(x: rect.minX * scale.width, y: (size.height - rect.maxY) * scale.height,
                            width: rect.width * scale.width, height: rect.height * scale.height)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels.isEmpty ? nil : image.cropping(to: pixels)
    }
}

/// 画面いっぱいにかぶせるパネル。前面のアプリは切り替えない
private final class RegionPanel: NSPanel {
    var onCancel: (() -> Void)?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        title = "翻訳する範囲を選択"
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

// MARK: - 囲む画面

/// 止めた画面を暗くし、囲んだところだけ元の明るさで見せる。描くのは Core Animation に任せる
private final class RegionView: NSView {
    /// 囲んだ範囲 (このビューの座標)。やめたら nil
    var onFinish: ((CGRect?) -> Void)?

    private let dim = CAShapeLayer()
    private let glow = CALayer()
    private let colors = CAGradientLayer()
    private let ring = CAShapeLayer()
    private let line = CAShapeLayer()
    private let hint = NSVisualEffectView()
    private var start: CGPoint?
    private var selection = CGRect.zero

    private static let minimum: CGFloat = 8

    init(frame: NSRect, image: CGImage) {
        super.init(frame: frame)
        let root = CALayer()
        root.frame = bounds
        root.contents = image
        root.contentsGravity = .resize
        // 自前のレイヤーを持つビューには子ビューを足せないので、案内の文字とは別のビューにする
        let canvas = NSView(frame: bounds)
        canvas.layer = root
        canvas.wantsLayer = true
        addSubview(canvas)

        dim.frame = bounds
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor.black.withAlphaComponent(0.38).cgColor
        root.addSublayer(dim)

        // 囲みの縁。クイック翻訳のパネルと同じ虹色
        glow.frame = bounds
        glow.isHidden = true
        colors.startPoint = CGPoint(x: 0, y: 1)
        colors.endPoint = CGPoint(x: 1, y: 0)
        colors.colors = QuickPanelTint.plain.spectrum.map(\.cgColor)
        ring.frame = bounds
        ring.fillColor = nil
        ring.strokeColor = NSColor.black.cgColor
        ring.lineWidth = 3
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 1
        ring.shadowRadius = 5
        ring.shadowOffset = .zero
        colors.frame = bounds
        glow.addSublayer(colors)
        glow.mask = ring
        root.addSublayer(glow)
        line.frame = bounds
        line.fillColor = nil
        line.strokeColor = NSColor.white.cgColor
        line.lineWidth = 1
        line.isHidden = true
        root.addSublayer(line)
        updateLayers()

        makeHint()
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .inVisibleRect, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited],
            owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("翻訳する範囲をドラッグで囲む。Esc でやめる")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 画面がすっと暗くなる
    func appear() {
        NSCursor.crosshair.set()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.16
        dim.add(fade, forKey: "in")
        hint.layer?.add(fade, forKey: "in")
    }

    private func makeHint() {
        let label = NSTextField(labelWithString: "訳したいところをドラッグで囲む　　esc でやめる")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        let size = CGSize(width: label.frame.width + 36, height: 36)
        hint.frame = CGRect(x: (bounds.width - size.width) / 2, y: bounds.height * 0.1, width: size.width, height: size.height)
        hint.material = .hudWindow
        hint.state = .active
        hint.appearance = NSAppearance(named: .vibrantDark)
        hint.wantsLayer = true
        hint.layer?.cornerRadius = size.height / 2
        hint.layer?.masksToBounds = true
        label.setFrameOrigin(CGPoint(x: 18, y: (size.height - label.frame.height) / 2))
        hint.addSubview(label)
        addSubview(hint)
    }

    private func updateLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds)
        let visible = start != nil && !selection.isEmpty
        if visible { path.addRect(selection) }
        dim.path = path
        glow.isHidden = !visible
        line.isHidden = !visible
        if visible {
            colors.frame = selection.insetBy(dx: -24, dy: -24)
            let edge = CGPath(rect: selection.insetBy(dx: -1.5, dy: -1.5), transform: nil)
            ring.path = edge
            line.path = CGPath(rect: selection.insetBy(dx: -0.5, dy: -0.5), transform: nil)
        }
        CATransaction.commit()
    }

    // MARK: - 操作

    /// 案内の上でもドラッグを始められるように、クリックは全部ここで受け取る
    override func hitTest(_ point: NSPoint) -> NSView? { self }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        start = convert(event.locationInWindow, from: nil)
        selection = .zero
        hint.isHidden = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(start.x - point.x), height: abs(start.y - point.y)).intersection(bounds)
        updateLayers()
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        guard selection.width >= Self.minimum, selection.height >= Self.minimum else {
            // 囲まずにクリックしただけなら、もう一度囲んでもらう
            start = nil
            selection = .zero
            hint.isHidden = false
            updateLayers()
            return
        }
        onFinish?(selection)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } // Esc
    }
}
#endif

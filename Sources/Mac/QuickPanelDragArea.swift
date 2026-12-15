#if os(macOS)
import AppKit
import SwiftUI

/// つかんで動かす場所。マウスの動きを画面の座標で伝える。
/// (動かしている間はウインドウごとマウスに付いていくので、SwiftUI の DragGesture では動きがわからない)
struct QuickPanelDragArea: NSViewRepresentable {
    var cursor: NSCursor = .openHand
    var onHover: (Bool) -> Void = { _ in }
    let onBegin: () -> Void
    /// つかんだ所からの移動量 (上が正)
    let onDrag: (CGSize) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) { view.area = self }

    final class DragView: NSView {
        var area: QuickPanelDragArea?
        private var start: CGPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            start = NSEvent.mouseLocation
            area?.onBegin()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let now = NSEvent.mouseLocation
            area?.onDrag(CGSize(width: now.x - start.x, height: now.y - start.y))
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            area?.onEnd()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            area?.cursor.set()
            area?.onHover(true)
        }

        override func mouseExited(with event: NSEvent) {
            if start == nil { NSCursor.arrow.set() }
            area?.onHover(false)
        }
    }
}

/// 広がった端の隅にある、大きさを変えるつまみ。角の丸みに沿った短い弧で見せる
struct QuickPanelGrip: View {
    let corner: QuickPanelLayout.Corner
    let onBegin: () -> Void
    let onDrag: (CGSize) -> Void
    let onEnd: () -> Void
    @State private var hovering = false
    @State private var dragging = false

    /// つまみの大きさと、ガラスの外にはみ出す分 (角の外側をつかんでも効くように)
    static let size: CGFloat = 30
    static let overhang = QuickPanelLayout.gripOverhang

    var body: some View {
        let lit = hovering || dragging
        Arc()
            .stroke(.primary, style: StrokeStyle(lineWidth: lit ? 4 : 2.5, lineCap: .round))
            .opacity(lit ? 0.7 : 0.25)
            .scaleEffect(x: corner.isLeft ? 1 : -1, y: corner.isTop ? 1 : -1)
            .animation(.snappy(duration: 0.18), value: lit)
            .allowsHitTesting(false)
            .frame(width: Self.size, height: Self.size)
            .background {
                QuickPanelDragArea(
                    cursor: cursor, onHover: { hovering = $0 },
                    onBegin: { dragging = true; onBegin() }, onDrag: onDrag,
                    onEnd: { dragging = false; onEnd() })
            }
            .offset(x: corner.isLeft ? -Self.overhang : Self.overhang, y: corner.isTop ? -Self.overhang : Self.overhang)
            .help("ドラッグして大きさを変える")
            .accessibilityHidden(true)
    }

    private var cursor: NSCursor {
        guard #available(macOS 15.0, *) else { return .crosshair }
        let position: NSCursor.FrameResizePosition = switch corner {
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        }
        return .frameResize(position: position, directions: .all)
    }

    /// 左上の角の弧 (ほかの角は裏返して使う)
    private struct Arc: Shape {
        func path(in rect: CGRect) -> Path {
            let inset: CGFloat = 6
            let center = QuickPanelGrip.overhang + QuickPanelGlass.radius
            return Path { path in
                path.addArc(center: CGPoint(x: center, y: center), radius: QuickPanelGlass.radius - inset,
                            startAngle: .degrees(192), endAngle: .degrees(258), clockwise: false)
            }
        }
    }
}
#endif

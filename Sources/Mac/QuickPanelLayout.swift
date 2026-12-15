#if os(macOS)
import CoreGraphics
import Foundation

/// クイック翻訳のパネルを出す位置と大きさ。読み取った文章のすぐそばに、長さに合わせた大きさで出す。
/// 座標は AppKit の画面の座標 (左下が原点)。
struct QuickPanelLayout: Equatable {
    var x: CGFloat
    var width: CGFloat
    /// 動かさない辺の位置。growsUp なら下の辺、そうでなければ上の辺
    var anchorY: CGFloat
    /// 訳文が伸びる向き (文章の上に出したときは上へ伸ばし、原文を隠さない)
    var growsUp: Bool
    var maxHeight: CGFloat

    static let minHeight: CGFloat = 64
    /// 出てきたばかりの高さの上限 (訳文が届くと伸びる)
    static let initialHeight: CGFloat = 130
    /// 上の端・下の端にマウスを寄せたときに広がる、見出しと操作の行
    static let headerHeight: CGFloat = 52
    static let footerHeight: CGFloat = 50
    /// 影と縁の光のための、ウインドウの内側の余白
    static let margin: CGFloat = 36
    /// 隅のつまみが、ガラスの外にはみ出す分
    static let gripOverhang: CGFloat = 6
    private static let gap: CGFloat = 14
    private static let lineHeight: CGFloat = 27
    /// 訳文の左右と上下の余白
    private static let sideInsets: CGFloat = 60
    private static let chrome: CGFloat = 40

    func frame(height: CGFloat) -> CGRect {
        let height = min(max(height, Self.minHeight), max(maxHeight, Self.minHeight))
        return CGRect(x: x, y: growsUp ? anchorY : anchorY - height, width: width, height: height)
    }

    /// パネルのウインドウ。いちばん広がったときの大きさで固定し、中のガラスだけを伸び縮みさせる
    /// (ウインドウの大きさを変えながら中身も動かすと、文字がぶれるため)
    var windowFrame: CGRect {
        let full = frame(height: maxHeight)
        return CGRect(x: full.minX - Self.margin, y: full.minY - Self.footerHeight - Self.margin,
                      width: full.width + Self.margin * 2,
                      height: full.height + Self.headerHeight + Self.footerHeight + Self.margin * 2)
    }

    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var isTop: Bool { self == .topLeft || self == .topRight }
        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    }

    /// 手で大きさを変えられる、いちばん狭い幅 (操作の行が収まる幅)
    static let minWidth: CGFloat = 320

    /// 手で決めた場所と大きさ
    init(text: CGRect, growsUp: Bool) {
        self.init(x: text.minX, width: text.width, anchorY: growsUp ? text.minY : text.maxY,
                  growsUp: growsUp, maxHeight: text.height)
    }

    init(x: CGFloat, width: CGFloat, anchorY: CGFloat, growsUp: Bool, maxHeight: CGFloat) {
        self.x = x
        self.width = width
        self.anchorY = anchorY
        self.growsUp = growsUp
        self.maxHeight = maxHeight
    }

    /// 隅をつかんで動かしたときの訳文の部分。向かいの隅は動かさず、limits (画面) の外へは広げない
    static func resize(_ text: CGRect, corner: Corner, by delta: CGSize, limits: CGRect) -> CGRect {
        var (left, right, bottom, top) = (text.minX, text.maxX, text.minY, text.maxY)
        if corner.isLeft {
            left = min(max(left + delta.width, min(limits.minX, text.minX)), right - minWidth)
        } else {
            right = max(min(right + delta.width, max(limits.maxX, text.maxX)), left + minWidth)
        }
        if corner.isTop {
            top = max(min(top + delta.height, max(limits.maxY, text.maxY)), bottom + minHeight)
        } else {
            bottom = min(max(bottom + delta.height, min(limits.minY, text.minY)), top - minHeight)
        }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    enum Edge { case header, body, footer }

    /// マウスがパネルのどこにあるか (外なら nil)。行が広がっている間は、その行の上も端とみなす
    static func edge(at point: CGPoint, text: CGRect, header: Bool, footer: Bool) -> Edge? {
        // 隅のつまみは少し外にはみ出している
        let slack = header || footer ? gripOverhang : 0
        guard point.x >= text.minX - slack, point.x <= text.maxX + slack else { return nil }
        let top = text.maxY + (header ? headerHeight + slack : 0)
        let bottom = text.minY - (footer ? footerHeight + slack : 0)
        guard point.y >= bottom, point.y <= top else { return nil }
        let zone = min(20, text.height * 0.3)
        if point.y >= text.maxY - zone { return .header }
        if point.y <= text.minY + zone { return .footer }
        return .body
    }

    /// 文章の長さから決める大きさ。短ければ小さく、長ければ横長に広げる
    static func estimate(text: String) -> CGSize {
        // 1 行に並べたときの幅。訳すと文字数は変わるが、占める広さはだいたい同じ
        var length: CGFloat = 0
        for character in text.prefix(4000) {
            length += (character.unicodeScalars.first?.value ?? 0) > 0x2E80 ? 17 : 8.5
        }
        let width = min(max((length * lineHeight * 2.2).squareRoot() + sideInsets, 350), 640)
        let breaks = CGFloat(text.prefix(4000).count { $0 == "\n" })
        let lines = (length / (width - sideInsets)).rounded(.up) + breaks
        return CGSize(width: width.rounded(), height: (lines * lineHeight + chrome).rounded())
    }

    /// - target: 読み取った場所 (選択範囲かウインドウ)。nil なら画面の中央の上寄り
    static func place(target: CGRect?, isSelection: Bool, size: CGSize, visible: CGRect) -> QuickPanelLayout {
        // 見出しと操作の行が広がる分も、画面の中に残す
        let inset = visible.insetBy(dx: 12, dy: 8)
        let screen = CGRect(x: inset.minX, y: inset.minY + footerHeight, width: inset.width,
                            height: inset.height - footerHeight - headerHeight)
        let limit = screen.height * 0.72
        let width = min(size.width, screen.width)
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, screen.minX), screen.maxX - width) }

        guard let target else {
            return QuickPanelLayout(x: clampX(screen.midX - width / 2), width: width,
                                    anchorY: screen.maxY - screen.height * 0.15, growsUp: false, maxHeight: limit)
        }

        if isSelection {
            let below = min(target.minY - gap - screen.minY, limit)
            let above = min(screen.maxY - target.maxY - gap, limit)
            let needed = min(size.height, 320)
            if below >= needed || (below >= above && below >= 220) {
                return QuickPanelLayout(x: clampX(target.minX), width: width, anchorY: target.minY - gap,
                                        growsUp: false, maxHeight: below)
            }
            if above >= needed || above >= 220 {
                return QuickPanelLayout(x: clampX(target.minX), width: width, anchorY: target.maxY + gap,
                                        growsUp: true, maxHeight: above)
            }
        }

        // 横に並べる。空きがなければ右端に重ねる
        let x: CGFloat
        if screen.maxX - target.maxX - gap >= width {
            x = target.maxX + gap
        } else if target.minX - gap - screen.minX >= width {
            x = target.minX - gap - width
        } else {
            x = clampX(target.maxX - width - 28)
        }
        let overlaps = x < target.maxX && x + width > target.minX
        let top = min(max(target.maxY - (overlaps ? 56 : 0), screen.minY + min(size.height, limit)), screen.maxY)
        return QuickPanelLayout(x: x, width: width, anchorY: top, growsUp: false, maxHeight: min(limit, top - screen.minY))
    }
}
#endif

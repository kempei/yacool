// アイコン用の SVG レイヤーを生成する。文字は CoreText でアウトライン化して path にする。
import CoreGraphics
import CoreText
import Foundation

let out = CommandLine.arguments[1]

func svgPath(_ path: CGPath) -> String {
    var d = ""
    path.applyWithBlock { el in
        let p = el.pointee.points
        func f(_ v: CGFloat) -> String { String(format: "%.2f", v) }
        switch el.pointee.type {
        case .moveToPoint: d += "M\(f(p[0].x)) \(f(p[0].y))"
        case .addLineToPoint: d += "L\(f(p[0].x)) \(f(p[0].y))"
        case .addQuadCurveToPoint: d += "Q\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y))"
        case .addCurveToPoint: d += "C\(f(p[0].x)) \(f(p[0].y)) \(f(p[1].x)) \(f(p[1].y)) \(f(p[2].x)) \(f(p[2].y))"
        case .closeSubpath: d += "Z"
        @unknown default: break
        }
    }
    return d
}

/// 文字列を指定の中心・高さに収めた path (SVG 座標系: y 下向き)
func glyphPath(_ text: String, font fontName: String, size: CGFloat, center: CGPoint) -> String {
    let font = CTFontCreateWithName(fontName as CFString, size, nil)
    let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    let line = CTLineCreateWithAttributedString(attr)
    let combined = CGMutablePath()
    let runs = CTLineGetGlyphRuns(line) as! [CTRun]
    for run in runs {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        for i in 0..<count {
            if let g = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) {
                combined.addPath(g, transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
            }
        }
    }
    let box = combined.boundingBoxOfPath
    // y を反転して中心に合わせる
    var t = CGAffineTransform(translationX: center.x - box.midX, y: center.y + box.midY)
    t = t.scaledBy(x: 1, y: -1)
    let flipped = combined.copy(using: &t)!
    return svgPath(flipped)
}

/// 角丸四角形 + しっぽ付きの吹き出し。重なりで穴が空かないよう、本体としっぽは別の path にする
func bubble(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, r: CGFloat, tailLeft: Bool) -> [String] {
    let body = CGMutablePath()
    body.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r)
    let p = CGMutablePath()
    // しっぽ (下辺から斜めに出る三角を丸めたもの)
    let bottom = y + h
    if tailLeft {
        p.move(to: CGPoint(x: x + w * 0.20, y: bottom - 20))
        p.addLine(to: CGPoint(x: x + w * 0.42, y: bottom - 20))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.10, y: bottom + h * 0.26), control: CGPoint(x: x + w * 0.24, y: bottom + h * 0.16))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.20, y: bottom - 20), control: CGPoint(x: x + w * 0.20, y: bottom + h * 0.08))
    } else {
        p.move(to: CGPoint(x: x + w * 0.80, y: bottom - 20))
        p.addLine(to: CGPoint(x: x + w * 0.58, y: bottom - 20))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.90, y: bottom + h * 0.26), control: CGPoint(x: x + w * 0.76, y: bottom + h * 0.16))
        p.addQuadCurve(to: CGPoint(x: x + w * 0.80, y: bottom - 20), control: CGPoint(x: x + w * 0.80, y: bottom + h * 0.08))
    }
    p.closeSubpath()
    return [svgPath(body), svgPath(p)]
}

func svg(_ body: String) -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    \(body)
    </svg>
    """
}

let blue = "#0B5FD0"

// 後ろの吹き出し (原文: A)
let backBubble = bubble(x: 150, y: 190, w: 440, h: 380, r: 120, tailLeft: true)
let letterA = glyphPath("A", font: "AvenirNext-Heavy", size: 300, center: CGPoint(x: 370, y: 380))
try svg("""
<g fill="#FFFFFF" opacity="0.55"><path d="\(backBubble[0])"/><path d="\(backBubble[1])"/></g>
<path fill="#FFFFFF" d="\(letterA)"/>
""").write(toFile: "\(out)/back.svg", atomically: true, encoding: .utf8)

// 前の吹き出し (訳文: 訳)
let frontBubble = bubble(x: 420, y: 400, w: 460, h: 400, r: 125, tailLeft: false)
let yaku = glyphPath("訳", font: "HiraginoSans-W7", size: 270, center: CGPoint(x: 650, y: 600))
try svg("""
<path fill="#FFFFFF" d="\(frontBubble[0])"/>
<path fill="#FFFFFF" d="\(frontBubble[1])"/>
""").write(toFile: "\(out)/front.svg", atomically: true, encoding: .utf8)
try svg("""
<path fill="\(blue)" d="\(yaku)"/>
""").write(toFile: "\(out)/glyph.svg", atomically: true, encoding: .utf8)
print("ok")

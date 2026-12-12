// アイコン用の SVG レイヤーを生成する (図鑑の挿絵のような線画の、横向きのヤク)。
// 毛並みは乱数 (固定シード) で引いた細い線で描くので、毎回同じ絵になる。
// 使い方: swift scripts/make-app-icon.swift Resources/AppIcon.icon/Assets [preview.svg]
import CoreGraphics
import Foundation

let out = CommandLine.arguments[1]
let previewPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// 再現できる乱数
struct RNG {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) % 1_000_000) / 1_000_000
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}
var rng = RNG(state: 20261212)

func svg(_ body: String) -> String {
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    \(body)
    </svg>
    """
}

// 色
let ink = "#1F1F1F"
let paper = "#F6F6F4"
let hoofColor = "#2A2A2A"

// MARK: 体の形 (左向き。肩のこぶが高く、背中は尻へ下がる)
let bodyLeft: CGFloat = 300
let bodyRight: CGFloat = 850
func top(_ x: CGFloat) -> CGFloat {
    x < 440 ? 300 + 0.0045 * (x - 440) * (x - 440) : 300 + 0.00062 * (x - 440) * (x - 440)
}
/// 毛の裾 (地面近くまで垂れる)
func hem(_ x: CGFloat) -> CGFloat {
    770 + 10 * sin(x / 31) + 6 * sin(x / 11)
}

// MARK: 毛並みの線
/// 上から下へ流れる毛の線。少し後ろ (右) へなびく
func hairStroke(x0: CGFloat, y0: CGFloat, length: CGFloat, drift: CGFloat, width: CGFloat, opacity: CGFloat) -> String {
    hairCurve(x0: x0, y0: y0, length: length, drift: drift, bend: rng.range(-10, 10), width: width, opacity: opacity)
}

/// S 字にゆるく曲がる毛の線
func hairCurve(x0: CGFloat, y0: CGFloat, length: CGFloat, drift: CGFloat, bend: CGFloat, width: CGFloat, opacity: CGFloat) -> String {
    let y1 = y0 + length
    let x1 = x0 + drift
    let c1 = P(x0 + bend, y0 + length * 0.35)
    let c2 = P(x1 - bend * 0.8, y0 + length * 0.7)
    return "<path d=\"M\(f(x0)) \(f(y0))C\(f(c1.x)) \(f(c1.y)) \(f(c2.x)) \(f(c2.y)) \(f(x1)) \(f(y1))\" stroke-width=\"\(f(width))\" stroke-opacity=\"\(String(format: "%.2f", opacity))\"/>"
}

var hair: [String] = []
// 体の毛: 背中から裾へ、何段にも重なって流れ落ちる
// 房ごとに 3〜5 本の線を同じ流れで並べる (版画の毛並みのように)。
// 背中から始まる長い房と、体の中ほどから始まる房の 2 段で、後ろへなびきながら流れ落ちる
for pass in 0..<2 {
    let clumps = pass == 0 ? 30 : 18
    for i in 0..<clumps {
        let x = bodyLeft + 4 + (bodyRight - bodyLeft - 40) * (CGFloat(i) + rng.range(0, 0.9)) / CGFloat(clumps)
        let t = top(x)
        let bottom = hem(x) + rng.range(0, 22)
        let start = pass == 0 ? t + rng.range(4, 40) : t + (bottom - t) * rng.range(0.3, 0.55)
        let length = bottom - start - rng.range(0, 30)
        guard length > 40 else { continue }
        let drift = rng.range(20, 60) * (length / 400)
        let bend = rng.range(-22, 22)
        let count = Int(rng.range(2, 5))
        for k in 0..<count {
            let dx = CGFloat(k) * rng.range(5, 8)
            hair.append(hairCurve(x0: x + dx, y0: start + rng.range(-6, 14), length: length * rng.range(0.82, 1.0),
                                  drift: drift + rng.range(-5, 5), bend: bend + rng.range(-4, 4),
                                  width: rng.range(1.6, 2.6), opacity: rng.range(0.4, 0.8)))
        }
    }
}
// 尻の輪郭 (後ろ脚の付け根から下へ)
for _ in 0..<5 {
    let x0 = rng.range(836, 860)
    let y0 = rng.range(400, 500)
    hair.append(hairStroke(x0: x0, y0: y0, length: hem(x0) - y0 + rng.range(-10, 20), drift: rng.range(6, 22),
                           width: rng.range(2, 3), opacity: 0.75))
}
// 背中の輪郭沿いの短い毛 (シルエットを毛羽立たせる)
var x = bodyLeft + 20
while x < bodyRight - 10 {
    let t = top(x)
    hair.append(hairStroke(x0: x, y0: t - rng.range(2, 8), length: rng.range(26, 60), drift: rng.range(4, 18),
                           width: rng.range(2.4, 3.6), opacity: 0.9))
    x += rng.range(9, 15)
}
// 尾 (尻から長い毛が垂れる)
for _ in 0..<8 {
    let x0 = rng.range(830, 856)
    let y0 = rng.range(410, 470)
    hair.append(hairStroke(x0: x0, y0: y0, length: rng.range(260, 360), drift: rng.range(14, 44),
                           width: rng.range(2, 3.2), opacity: rng.range(0.6, 0.9)))
}
// 胸から首の毛 (前へ少しなびく)
for _ in 0..<18 {
    let x0 = rng.range(272, 330)
    let y0 = rng.range(480, 620)
    hair.append(hairStroke(x0: x0, y0: y0, length: rng.range(80, 180), drift: rng.range(-20, 4),
                           width: rng.range(2, 3.2), opacity: rng.range(0.6, 0.9)))
}
// 裾の毛先 (ふぞろいに地面へ届く)
x = bodyLeft + 4
while x < bodyRight {
    let h = hem(x)
    let start = h - rng.range(50, 110)
    hair.append(hairStroke(x0: x, y0: start, length: h - start + rng.range(4, 30), drift: rng.range(0, 14),
                           width: rng.range(2, 3.2), opacity: 0.85))
    x += rng.range(8, 14)
}

// MARK: 体の地の色 (紙色で塗って、背景からわずかに浮かせる)
var fillPath = "M\(f(bodyLeft)) \(f(top(bodyLeft)))"
var sx = bodyLeft
while sx <= bodyRight { fillPath += "L\(f(sx)) \(f(top(sx)))"; sx += 10 }
fillPath += "C870 430 878 520 870 \(f(hem(bodyRight)))"
sx = bodyRight
while sx >= bodyLeft { fillPath += "L\(f(sx)) \(f(hem(sx) - 6))"; sx -= 10 }
fillPath += "L262 700L250 560Z"

// MARK: 頭 (低く垂れ、鼻先は左下)
let headFill = "M318 418C282 420 246 438 224 470C204 504 180 528 158 548" +
    "C144 560 140 578 152 588C166 598 186 598 202 592" +
    "C218 600 232 614 246 624L320 640Z"
let headLine = "M300 420C272 424 244 440 224 470C204 504 180 528 158 548" +
    "C144 560 140 578 152 588C166 598 186 598 202 592C218 600 232 614 246 624"
let nostril = "M160 566Q166 560 172 568"
let mouth = "M170 590Q188 586 204 592"
let eye = "M206 500Q216 492 228 500Q216 506 206 500Z"
let ear = "M296 470C318 458 344 460 358 474C340 486 314 486 296 470Z"

// MARK: 角 (根元が太く、先へ向かって細くなる)
func horn(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint, width: CGFloat) -> (shape: String, rings: String) {
    func bezier(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return P(u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p3.x,
                 u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p3.y)
    }
    var left: [CGPoint] = [], right: [CGPoint] = [], rings = ""
    let n = 30
    for i in 0...n {
        let t = CGFloat(i) / CGFloat(n)
        let p = bezier(t)
        let q = bezier(min(1, t + 0.01)), r = bezier(max(0, t - 0.01))
        var dx = q.x - r.x, dy = q.y - r.y
        let len = max(0.001, sqrt(dx * dx + dy * dy)); dx /= len; dy /= len
        let w = width * (1 - t * 0.92) / 2
        left.append(P(p.x - dy * w, p.y + dx * w))
        right.append(P(p.x + dy * w, p.y - dx * w))
        // 根元近くの節
        if i > 1 && i < 12 && i % 2 == 0 {
            rings += "M\(f(p.x - dy * w)) \(f(p.y + dx * w))L\(f(p.x + dy * w)) \(f(p.y - dx * w))"
        }
    }
    var d = "M\(f(left[0].x)) \(f(left[0].y))"
    for p in left.dropFirst() { d += "L\(f(p.x)) \(f(p.y))" }
    for p in right.reversed() { d += "L\(f(p.x)) \(f(p.y))" }
    return (d + "Z", rings)
}
let nearHorn = horn(P(262, 440), P(214, 418), P(196, 338), P(238, 296), width: 34)
let farHorn = horn(P(300, 426), P(342, 404), P(356, 334), P(318, 296), width: 30)

// MARK: 脚とひづめ (毛の裾から下だけ見える)
func leg(from a: CGPoint, to b: CGPoint, width: CGFloat) -> String {
    let outline = "<path d=\"M\(f(a.x)) \(f(a.y))L\(f(b.x)) \(f(b.y))\" stroke=\"\(ink)\" stroke-width=\"\(f(width + 8))\" stroke-linecap=\"round\" fill=\"none\"/>"
    let inner = "<path d=\"M\(f(a.x)) \(f(a.y))L\(f(b.x)) \(f(b.y))\" stroke=\"\(paper)\" stroke-width=\"\(f(width))\" stroke-linecap=\"round\" fill=\"none\"/>"
    // ひづめ (二つに割れた蹄)
    let hoof = "<path fill=\"\(hoofColor)\" stroke=\"none\" d=\"M\(f(b.x - width / 2 - 4)) \(f(b.y - 6))L\(f(b.x + width / 2 + 4)) \(f(b.y - 6))" +
        "L\(f(b.x + width / 2 + 8)) \(f(b.y + 22))L\(f(b.x - width / 2 - 10)) \(f(b.y + 22))Z\"/>" +
        "<path d=\"M\(f(b.x)) \(f(b.y - 2))L\(f(b.x - 2)) \(f(b.y + 22))\" stroke=\"\(paper)\" stroke-width=\"3\"/>"
    return outline + inner + hoof
}
let farLegs = leg(from: P(372, 730), to: P(382, 836), width: 30) + leg(from: P(700, 740), to: P(688, 836), width: 30)
let nearLegs = leg(from: P(310, 730), to: P(272, 846), width: 34) + leg(from: P(768, 746), to: P(752, 850), width: 34)

// 頭まわりは少し大きく描く
let headScale = "translate(310 520) scale(1.14) translate(-310 -520)"
// 額と頬の毛
var faceHair: [String] = []
for _ in 0..<10 {
    let x0 = rng.range(232, 290)
    let y0 = rng.range(452, 478)
    faceHair.append(hairStroke(x0: x0, y0: y0, length: rng.range(24, 46), drift: rng.range(-20, -6),
                               width: rng.range(2, 3), opacity: 0.85))
}
// あごひげ
for _ in 0..<12 {
    let x0 = rng.range(205, 250)
    let y0 = rng.range(588, 610)
    faceHair.append(hairStroke(x0: x0, y0: y0, length: rng.range(30, 66), drift: rng.range(-6, 8),
                               width: rng.range(2, 3.2), opacity: 0.85))
}
for _ in 0..<6 {
    let x0 = rng.range(240, 280)
    let y0 = rng.range(520, 560)
    faceHair.append(hairStroke(x0: x0, y0: y0, length: rng.range(30, 50), drift: rng.range(-6, 6),
                               width: rng.range(1.8, 2.6), opacity: 0.6))
}

// MARK: 書き出し
let figure = """
<g transform="translate(512 528) scale(1.0) translate(-510 -545)">
<g fill="none" stroke="\(ink)" stroke-linecap="round">
\(farLegs)
<g transform="\(headScale)">
<path fill="\(paper)" stroke-width="5" d="\(farHorn.shape)"/>
<path stroke-width="3" d="\(farHorn.rings)"/>
</g>
</g>
<path fill="\(paper)" d="\(fillPath)"/>
<path fill="\(paper)" transform="\(headScale)" d="\(headFill)"/>
<g fill="none" stroke="\(ink)" stroke-linecap="round">
\(nearLegs)
\(hair.joined(separator: "\n"))
<g transform="\(headScale)">
<path stroke-width="5" d="\(headLine)"/>
<path stroke-width="4" d="\(nostril)"/>
<path stroke-width="4" d="\(mouth)"/>
<path fill="\(ink)" stroke-width="2" d="\(eye)"/>
<path fill="\(paper)" stroke-width="4" d="\(ear)"/>
<path fill="\(paper)" stroke-width="5" d="\(nearHorn.shape)"/>
<path stroke-width="3" d="\(nearHorn.rings)"/>
\(faceHair.joined(separator: "\n"))
</g>
</g>
</g>
"""
try svg(figure).write(toFile: "\(out)/yak.svg", atomically: true, encoding: .utf8)

// 確認用: 背景を付けた 1 枚 (Icon Composer の効果は含まない)
if let previewPath {
    let background = """
    <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#E9E9E6"/><stop offset="1" stop-color="#C9C9C5"/>
    </linearGradient></defs>
    <rect width="1024" height="1024" rx="230" fill="url(#bg)"/>
    """
    try svg(background + figure).write(toFile: previewPath, atomically: true, encoding: .utf8)
}
print("ok")

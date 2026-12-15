#if os(macOS)
import AppKit

/// 読んでいるアプリのアイコンから、ガラスに差す色を選ぶ。
/// 画面の色を直接調べるには画面収録の許可が要るので、その場の色になじむ手がかりとしてアイコンを使う
struct QuickPanelTint: Equatable {
    /// 基準の色
    let main: NSColor
    /// 基準の色から両隣の色相へ移ろい、また基準の色へ戻る虹色 (輪につながる)
    let spectrum: [NSColor]

    /// 色相のずらし方。色の輪を一周させると元の色がわからなくなるので、両隣までにする
    private static let offsets: [CGFloat] = [0, 0.1, 0.2, 0.1, 0, -0.1, -0.2, -0.1, 0]

    /// 色みのないアイコンのときの、静かな青
    static let plain = QuickPanelTint(hue: 0.58, saturation: 0.6)

    init(hue: CGFloat, saturation: CGFloat) {
        let colors = Self.offsets.map { offset in
            let hue = (hue + offset + 1).truncatingRemainder(dividingBy: 1)
            // 緑は同じ鮮やかさでも目にきついので、少し淡くする
            let green = max(0, 1 - abs(hue - 0.32) / 0.16)
            return NSColor(hue: hue, saturation: saturation * (1 - 0.4 * green), brightness: 1, alpha: 1)
        }
        main = colors[0]
        spectrum = colors
    }

    init(icon: NSImage?) {
        guard let icon, let pixels = Self.pixels(of: icon), let found = Self.dominant(pixels) else {
            self = .plain
            return
        }
        self.init(hue: found.hue, saturation: min(0.85, max(0.6, found.saturation)))
    }

    /// 鮮やかな画素がいちばん多く集まる色相。色みがほとんどなければ nil
    static func dominant(_ pixels: [(red: CGFloat, green: CGFloat, blue: CGFloat)]) -> (hue: CGFloat, saturation: CGFloat)? {
        let count = 18
        var weights = [CGFloat](repeating: 0, count: count)
        var hues = weights, saturations = weights
        for pixel in pixels {
            let high = max(pixel.red, pixel.green, pixel.blue), low = min(pixel.red, pixel.green, pixel.blue)
            guard high > 0.2, high - low > 0.15 else { continue }
            let color = NSColor(srgbRed: pixel.red, green: pixel.green, blue: pixel.blue, alpha: 1)
            let bin = min(count - 1, Int(color.hueComponent * CGFloat(count)))
            let weight = high - low
            weights[bin] += weight
            hues[bin] += color.hueComponent * weight
            saturations[bin] += color.saturationComponent * weight
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
              weights[best] > CGFloat(pixels.count) * 0.02 else { return nil }
        return (hues[best] / weights[best], saturations[best] / weights[best])
    }

    private static func pixels(of icon: NSImage) -> [(red: CGFloat, green: CGFloat, blue: CGFloat)]? {
        let side = 32
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return (0..<side * side).compactMap { index in
            guard data[index * 4 + 3] > 200 else { return nil }
            return (CGFloat(data[index * 4]) / 255, CGFloat(data[index * 4 + 1]) / 255, CGFloat(data[index * 4 + 2]) / 255)
        }
    }
}
#endif

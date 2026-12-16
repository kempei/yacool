import CoreGraphics
import CoreText
import Foundation
import Vision

/// 画像の中の文字を読み取る。OS の文字認識 (Vision) を使い、画像も文字も端末の外に送らない。
enum ImageTextReader {
    /// 時間がかかるので、メインスレッド以外から呼ぶ
    static func read(_ image: CGImage) async throws -> String {
        async let vertical = documentText(in: image)
        let text = ImageTextLayout.text(from: try lines(in: image))
        // ふつうの文字認識は縦書きを読めず、何も返さないか、まわりの横書きだけを返す
        let other = await vertical
        return other.count > text.count * 3 / 2 ? other : text
    }

    static func lines(in image: CGImage) throws -> [ImageTextLayout.Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let size = CGSize(width: image.width, height: image.height)
        return (request.results ?? []).compactMap { found in
            guard let best = found.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
            // Vision は左下が原点で、0 から 1 の割合
            let box = found.boundingBox
            return ImageTextLayout.Line(text: best.string, box: CGRect(
                x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                width: box.width * size.width, height: box.height * size.height))
        }
    }

    /// 書類の読み取り (縦書きも読める)。使えない OS では空
    private static func documentText(in image: CGImage) async -> String {
        guard #available(iOS 26, macOS 26, *) else { return "" }
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        let found = try? await request.perform(on: image)
        return ImageTextLayout.text(fromParagraphs: found?.first?.document.paragraphs.map(\.transcript) ?? [])
    }

    /// 文字認識のモデルを OS に準備させておく。
    /// アプリを入れた (更新した) あとの最初の 1 回だけ数十秒かかり、2 回目からは一瞬で終わる
    static func prepare() async {
        guard let image = sample() else { return }
        _ = try? await read(image)
    }

    /// 準備のために読ませる、短い文字の画像
    private static func sample() -> CGImage? {
        guard let context = CGContext(
            data: nil, width: 480, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 80))
        let font = CTFontCreateUIFontForLanguage(.system, 32, "ja" as CFString)
        let text = NSAttributedString(string: "Hello, world. 翻訳します。",
                                      attributes: [.init(kCTFontAttributeName as String): font as Any])
        context.textPosition = CGPoint(x: 20, y: 28)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }
}

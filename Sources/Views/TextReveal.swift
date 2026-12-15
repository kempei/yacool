import SwiftUI

/// 流れ込む訳文を、ぼけた状態から文字の順にピントを合わせながら出す。
/// 出し終えたら、選択できる普通の Text に置き換える (TextRenderer を付けた Text は選択と相性が悪いため)。
struct RevealingText: View {
    let text: Text
    /// 文字数 (増えたぶんだけ続きを出す)
    let count: Int
    /// 訳し終えたか
    let finished: Bool
    /// まだ出し始めない (パネルが現れるのを待つ)
    var held = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed: Double = 0
    @State private var settled = false

    var body: some View {
        if #available(macOS 15.0, iOS 18.0, *), !reduceMotion, !settled {
            text
                .textRenderer(FocusRenderer(revealed: revealed))
                .onAppear { advance() }
                .onChange(of: count) { advance() }
                .onChange(of: held) { advance() }
                .task(id: finished && !held ? count : -1) {
                    guard finished, !held else { return }
                    try? await Task.sleep(for: .seconds(Self.duration + 0.1))
                    if !Task.isCancelled { settled = true }
                }
        } else {
            text.textSelection(.enabled)
        }
    }

    private static let duration = 0.45

    private func advance() {
        guard !held else { return }
        withAnimation(.easeOut(duration: Self.duration)) {
            revealed = Double(count) + FocusRenderer.window
        }
    }
}

/// revealed 番目までの文字を出す。境目の window 文字ぶんは、ぼけと薄さを少しずつ変える
struct FocusRenderer: Animatable {
    static let window: Double = 14
    var revealed: Double

    var animatableData: Double {
        get { revealed }
        set { revealed = newValue }
    }

    /// 文字の見え具合 (0: 見えない、1: くっきり)
    static func sharpness(at index: Int, revealed: Double) -> Double {
        min(1, max(0, (revealed - Double(index)) / window))
    }
}

@available(macOS 15.0, iOS 18.0, *)
extension FocusRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var index = 0
        for line in layout {
            let length = line.reduce(0) { $0 + $1.count }
            // 出し終えた行はまとめて描く (長い文章でも軽いように)
            if Self.sharpness(at: index + length, revealed: revealed) >= 1 {
                context.draw(line)
                index += length
                continue
            }
            for run in line {
                for glyph in run {
                    let sharpness = Self.sharpness(at: index, revealed: revealed)
                    index += 1
                    if sharpness <= 0 { continue }
                    if sharpness >= 1 {
                        context.draw(glyph)
                        continue
                    }
                    var copy = context
                    copy.opacity = sharpness
                    copy.addFilter(.blur(radius: (1 - sharpness) * 7))
                    copy.translateBy(x: 0, y: (1 - sharpness) * 3)
                    copy.draw(glyph)
                }
            }
        }
    }
}

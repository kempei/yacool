#if os(macOS)
import CoreGraphics
import Testing
@testable import Yacool

@MainActor
struct QuickTranslateEffectsTests {
    @Test func flipsAccessibilityCoordinates() {
        let rect = QuickTranslateEffects.flip(CGRect(x: 100, y: 50, width: 300, height: 200), primaryHeight: 1000)
        #expect(rect == CGRect(x: 100, y: 750, width: 300, height: 200))
        // 主画面の上に並べた画面 (AX では y が負)
        #expect(QuickTranslateEffects.flip(CGRect(x: 0, y: -500, width: 10, height: 100), primaryHeight: 1000).minY == 1400)
    }

    // MARK: - 色

    @Test func picksTheMostCommonVividColor() throws {
        let white = Array(repeating: (red: CGFloat(1), green: CGFloat(1), blue: CGFloat(1)), count: 60)
        let blue = Array(repeating: (red: CGFloat(0.1), green: CGFloat(0.4), blue: CGFloat(0.9)), count: 30)
        let red = Array(repeating: (red: CGFloat(0.9), green: CGFloat(0.1), blue: CGFloat(0.1)), count: 10)
        let found = try #require(QuickPanelTint.dominant(white + blue + red))
        #expect(abs(found.hue - 0.604) < 0.01)
        // 白黒のアイコンには色みがない
        #expect(QuickPanelTint.dominant(white) == nil)
    }

    @Test func spectrumStaysAroundTheBaseColorAndLoops() {
        for base in [0.02, 0.33, 0.6, 0.97] as [CGFloat] {
            let tint = QuickPanelTint(hue: base, saturation: 0.7)
            #expect(tint.spectrum.first == tint.main && tint.spectrum.last == tint.main)
            for color in tint.spectrum {
                let distance = abs(color.hueComponent - base)
                #expect(min(distance, 1 - distance) < 0.21)
            }
            #expect(Set(tint.spectrum.map { Int($0.hueComponent * 100) }).count >= 5)
        }
    }

    // MARK: - 位置と大きさ

    private let visible = CGRect(x: 0, y: 0, width: 2000, height: 1200)

    @Test func longerTextGetsALargerPanel() {
        let short = QuickPanelLayout.estimate(text: "Good morning.")
        let medium = QuickPanelLayout.estimate(text: String(repeating: "Good morning. ", count: 20))
        let long = QuickPanelLayout.estimate(text: String(repeating: "Good morning. ", count: 300))
        #expect(short.width == 350)
        #expect(medium.width > short.width && medium.height > short.height)
        #expect(long.width == 640 && long.height > medium.height)
    }

    @Test func opensBelowTheSelectionAndAboveNearTheBottom() {
        let size = CGSize(width: 400, height: 240)
        let upper = QuickPanelLayout.place(target: CGRect(x: 300, y: 800, width: 500, height: 40), isSelection: true, size: size, visible: visible)
        #expect(!upper.growsUp && upper.x == 300)
        #expect(upper.frame(height: 200).maxY < 800)
        let lower = QuickPanelLayout.place(target: CGRect(x: 1900, y: 60, width: 90, height: 40), isSelection: true, size: size, visible: visible)
        #expect(lower.growsUp)
        #expect(lower.frame(height: 200).minY > 100)
        // 右端では画面の中に収める
        #expect(lower.frame(height: 200).maxX <= visible.maxX)
    }

    @Test func sitsBesideTheWindowWhenThereIsRoom() {
        let size = CGSize(width: 600, height: 480)
        let window = CGRect(x: 100, y: 200, width: 900, height: 900)
        #expect(QuickPanelLayout.place(target: window, isSelection: false, size: size, visible: visible).x > window.maxX)
        for target in [window, visible, CGRect(x: 1500, y: 0, width: 500, height: 100)] {
            let layout = QuickPanelLayout.place(target: target, isSelection: false, size: size, visible: visible)
            #expect(visible.contains(layout.frame(height: 5000)))
        }
    }

    @Test func opensRowsOnlyNearTheEdges() {
        let text = CGRect(x: 100, y: 100, width: 400, height: 200)
        func edge(_ x: CGFloat, _ y: CGFloat, header: Bool = false, footer: Bool = false) -> QuickPanelLayout.Edge? {
            QuickPanelLayout.edge(at: CGPoint(x: x, y: y), text: text, header: header, footer: footer)
        }
        #expect(edge(200, 200) == .body)
        #expect(edge(200, 295) == .header)
        #expect(edge(200, 105) == .footer)
        #expect(edge(50, 200) == nil)
        // 広がった行の上は、広がっている間だけパネルの中とみなす
        #expect(edge(200, 330) == nil)
        #expect(edge(200, 330, header: true) == .header)
        #expect(edge(200, 70, footer: true) == .footer)
    }

    @Test func resizingKeepsTheOppositeCorner() {
        let text = CGRect(x: 300, y: 300, width: 400, height: 200)
        let limits = CGRect(x: 0, y: 0, width: 1000, height: 800)
        for corner in QuickPanelLayout.Corner.allCases {
            let out = CGSize(width: corner.isLeft ? -50 : 50, height: corner.isTop ? 40 : -40)
            func check(_ result: CGRect) {
                #expect(corner.isLeft ? result.maxX == text.maxX : result.minX == text.minX)
                #expect(corner.isTop ? result.minY == text.minY : result.maxY == text.maxY)
            }
            let wider = QuickPanelLayout.resize(text, corner: corner, by: out, limits: limits)
            #expect(wider.size == CGSize(width: 450, height: 240))
            check(wider)
            // 縮めすぎても、読める大きさで止まる
            let tiny = QuickPanelLayout.resize(
                text, corner: corner, by: CGSize(width: -out.width * 100, height: -out.height * 100), limits: limits)
            #expect(tiny.size == CGSize(width: QuickPanelLayout.minWidth, height: QuickPanelLayout.minHeight))
            check(tiny)
            // 画面の外へは広げない
            let huge = QuickPanelLayout.resize(
                text, corner: corner, by: CGSize(width: out.width * 100, height: out.height * 100), limits: limits)
            #expect(limits.contains(huge))
            check(huge)
            for growsUp in [false, true] {
                let layout = QuickPanelLayout(text: wider, growsUp: growsUp)
                #expect(layout.frame(height: wider.height) == wider)
            }
        }
    }

    @Test func revealsFromTheStart() {
        // すべて出し終える位置まで進めば、最後の文字もくっきりする
        let end = 40 + FocusRenderer.window
        #expect(FocusRenderer.sharpness(at: 40, revealed: end) == 1)
        #expect(FocusRenderer.sharpness(at: 0, revealed: 0) == 0)
        #expect(FocusRenderer.sharpness(at: 5, revealed: 12) > FocusRenderer.sharpness(at: 10, revealed: 12))
    }
}
#endif

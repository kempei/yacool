import SwiftUI

/// ガラスの見た目。クイック翻訳のパネルと翻訳画面の両方に使う
enum GlassStyle: String, CaseIterable, Identifiable {
    /// 縁に虹色が差す、厚みのある色ガラス
    case color
    /// iPhone のホーム画面でフォルダを開いたときのような、色の付かない平たいガラス
    case clear

    static let defaultsKey = "glassStyle"

    var id: Self { self }

    var displayName: String {
        switch self {
        case .color: "色ガラス"
        case .clear: "透明"
        }
    }
}

struct GlassStyleSettingsSection: View {
    @AppStorage(GlassStyle.defaultsKey) private var style = GlassStyle.color

    var body: some View {
        Section {
            Picker("ガラス", selection: $style) {
                ForEach(GlassStyle.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("見た目")
        } footer: {
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var note: String {
        #if os(macOS)
        "「透明」は、色の付かない平たいガラスです。クイック翻訳のパネルと翻訳画面の両方に使い、ウインドウの後ろの色が透けて見えます。"
        #else
        "「透明」は、ホーム画面でフォルダを開いたときのような、色の付かない平たいガラスです。"
        #endif
    }
}

/// 平たいガラスの縁。上下の辺は光を受けて白く光り、左右の辺は細い影の線になる
struct FlatGlassRim: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = colorScheme == .dark
        GeometryReader { proxy in
            // 角の丸みの分だけで光が消えるようにする (高さが変わっても同じ見え方にする)
            let corner = min(0.5, radius / max(1, proxy.size.height))
            ZStack {
                shape.strokeBorder(.black.opacity(dark ? 0.45 : 0.22), lineWidth: 0.5)
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(dark ? 0.75 : 1), location: 0),
                            .init(color: .white.opacity(dark ? 0.1 : 0.25), location: corner),
                            .init(color: .white.opacity(dark ? 0.1 : 0.25), location: 1 - corner),
                            .init(color: .white.opacity(dark ? 0.6 : 1), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 翻訳画面の地
struct TranslatorCanvas: View {
    @AppStorage(GlassStyle.defaultsKey) private var style = GlassStyle.color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = colorScheme == .dark
        if style == .clear, !reduceTransparency {
            #if os(macOS)
            // ダークで後ろが明るいときも、白い文字を読めるようにする
            WindowBackdrop().overlay(.black.opacity(dark ? 0.36 : 0))
            #else
            // iPhone ではアプリの後ろが見えないので、ぼかした壁紙のような色を敷いて、ガラスに透けさせる
            BlurredWallpaper(dark: dark)
            #endif
        } else {
            TranslationSlab.canvas(dark: dark)
        }
    }
}

#if os(iOS)
/// アイコンの色のにじみを散らした、ぼかした壁紙のような地
private struct BlurredWallpaper: View {
    let dark: Bool

    /// 色と、画面に対する中心と半径 (半径は幅に対する割合)
    private static let blobs: [(color: Int, x: CGFloat, y: CGFloat, radius: CGFloat)] = [
        (0, 0.05, 0.05, 0.95), (2, 0.95, 0.28, 0.85), (1, 0.1, 0.55, 0.8),
        (3, 0.85, 0.68, 0.75), (4, 0.15, 0.95, 0.8), (1, 0.95, 1, 0.6),
    ]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                TranslationSlab.canvas(dark: dark)
                ForEach(Self.blobs.indices, id: \.self) { index in
                    let blob = Self.blobs[index]
                    let color = Color(cgColor: TranslationSlab.colors[blob.color])
                    RadialGradient(
                        colors: [color.opacity(dark ? 0.42 : 0.6), color.opacity(dark ? 0.16 : 0.24), color.opacity(0)],
                        center: UnitPoint(x: blob.x, y: blob.y),
                        startRadius: 0, endRadius: proxy.size.width * blob.radius)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
#endif

#if os(macOS)
/// ウインドウの後ろをぼかして見せる
private struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
#endif

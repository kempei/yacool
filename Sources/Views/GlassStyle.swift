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
        "「透明」は、色の付かない平たいガラスです。クイック翻訳のパネルと翻訳画面の両方に使います。"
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
        #if os(iOS)
        if style == .clear, !reduceTransparency {
            // アプリの後ろは見えないので、ぼかした壁紙のような色を敷いて、ガラスに透けさせる
            BlurredWallpaper(dark: dark)
        } else {
            TranslationSlab.canvas(dark: dark)
        }
        #else
        // Mac ではどちらのガラスでも地は同じ。訳文の台だけが変わる
        TranslationSlab.canvas(dark: dark)
        #endif
    }
}

#if os(iOS)
/// アイコンの色のにじみを散らした、ぼかした壁紙のような地
private struct BlurredWallpaper: View {
    let dark: Bool

    /// iPhone の画面の大きさで描いて引き伸ばす。横長の画面でも、色の混ざり方が同じになる
    private static let size = CGSize(width: 390, height: 844)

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
                        startRadius: 0, endRadius: Self.size.width * blob.radius)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .scaleEffect(
                x: proxy.size.width / Self.size.width, y: proxy.size.height / Self.size.height, anchor: .topLeading)
        }
        .accessibilityHidden(true)
    }
}
#endif

#if os(macOS)
/// 一色の地に置くガラスの板。iPhone のホーム画面でフォルダを開いたときのガラスの縁をなぞる。
/// - 上下の辺と角は、細く鋭い白い線で光る
/// - 左右の辺は光が弱まり、外側に暗い線が出る
/// - 縁のすぐ内側は、丸みに沿って明るさがなだらかに変わる
struct GlassPane: View {
    static let radius: CGFloat = 38
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let dark: Bool

    var body: some View {
        GeometryReader { proxy in
            let corner = min(0.5, Self.radius * 1.5 / max(1, proxy.size.height))
            ZStack {
                // 白い線が光って見えるよう、ライトでは地より少し沈んだ色にする
                Self.shape
                    .fill(LinearGradient(colors: body(of: dark), startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(dark ? 0.4 : 0.13), radius: 14, y: 5)
                // 縁の丸み。上下は光を集めて明るく、左右は影になる
                ZStack {
                    Self.shape.stroke(sides(.black.opacity(dark ? 0.35 : 0.11), corner: corner), lineWidth: 8).blur(radius: 5)
                    Self.shape.stroke(ends(.white.opacity(dark ? 0.34 : 1), side: 0, corner: corner), lineWidth: 14).blur(radius: 6)
                }
                .clipShape(Self.shape)
                // 外側の暗い線
                Self.shape.inset(by: -0.5)
                    .stroke(sides(.black.opacity(dark ? 0.9 : 0.42), rest: dark ? 0.5 : 0.28, corner: corner), lineWidth: 1)
                // 鋭い照り返し
                Self.shape.strokeBorder(ends(.white.opacity(dark ? 0.9 : 1), side: dark ? 0.22 : 0.6, corner: corner), lineWidth: 1.5)
            }
        }
    }

    private func body(of dark: Bool) -> [Color] {
        dark
            ? [Color(red: 0.20, green: 0.21, blue: 0.25), Color(red: 0.16, green: 0.17, blue: 0.21)]
            : [Color(red: 0.915, green: 0.925, blue: 0.945), Color(red: 0.935, green: 0.943, blue: 0.96)]
    }

    /// 上下の辺で濃く、左右の辺では side 倍に弱まる
    private func ends(_ color: Color, side: Double, corner: CGFloat) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: color, location: 0), .init(color: color.opacity(0.9), location: corner * 0.35),
                .init(color: color.opacity(side), location: corner), .init(color: color.opacity(side), location: 1 - corner),
                .init(color: color.opacity(0.9), location: 1 - corner * 0.35), .init(color: color, location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
    }

    /// 左右の辺で濃く、上下の辺では rest 倍に弱まる
    private func sides(_ color: Color, rest: Double = 0, corner: CGFloat) -> LinearGradient {
        LinearGradient(
            stops: [
                .init(color: color.opacity(rest), location: 0), .init(color: color, location: corner),
                .init(color: color, location: 1 - corner), .init(color: color.opacity(rest), location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
    }
}
#endif

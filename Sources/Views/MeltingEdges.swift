import SwiftUI

/// 上下の端にかかった文字を、色ガラスの縁に溶けるようにぼかす。
/// くっきりした文字から、ぼかした写しへ入れ替えていく。縁から遠いうちはごくわずかにぼかし、縁の直前で一気に溶かす。
/// 写しを作るのは端にかかっている段落だけなので、長い文章でもスクロールは重くならない
@MainActor
@Observable
final class MeltingState {
    /// 上下の外側に隠れている文章があるか (0〜1)。端まで送り切った側は 0 にして、最初と最後の行をはっきり見せる
    fileprivate(set) var top: CGFloat = 0
    fileprivate(set) var bottom: CGFloat = 0
    /// 下に浮かぶボタンのための余白。文章はこの下も通るので、その分だけ端を下げる
    fileprivate(set) var bottomInset: CGFloat = 0
}

extension EnvironmentValues {
    /// 入れていなければ、ぼかさない
    @Entry fileprivate(set) var melting: MeltingState?
}

extension View {
    /// スクロールする文章に付ける。中の段落には meltsAtEdges を付ける
    @ViewBuilder
    func meltingEdges() -> some View {
        if #available(macOS 15, iOS 18, *) {
            modifier(MeltingEdges())
        } else {
            self
        }
    }

    /// - copy: ぼかして重ねる写し。見た目はこのビューと同じにする。nil ならぼかさない
    func meltsAtEdges<Copy: View>(@ViewBuilder copy: () -> Copy?) -> some View {
        modifier(MeltingText(copy: copy()))
    }
}

@available(macOS 15, iOS 18, *)
private struct MeltingEdges: ViewModifier {
    @State private var state = MeltingState()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct Hidden: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var bottomInset: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Hidden.self) { geometry in
                // 刻みを粗くして、スクロール中に描き直す回数を減らす
                func amount(_ distance: CGFloat) -> CGFloat { (min(1, max(0, distance / 28)) * 14).rounded() / 14 }
                return Hidden(
                    top: amount(geometry.contentOffset.y + geometry.contentInsets.top),
                    bottom: amount(geometry.contentSize.height + geometry.contentInsets.bottom
                        - geometry.contentOffset.y - geometry.containerSize.height),
                    bottomInset: geometry.contentInsets.bottom)
            } action: { _, hidden in
                if state.top != hidden.top { state.top = hidden.top }
                if state.bottom != hidden.bottom { state.bottom = hidden.bottom }
                if state.bottomInset != hidden.bottomInset { state.bottomInset = hidden.bottomInset }
            }
            .environment(\.melting, reduceTransparency ? nil : state)
    }
}

private struct MeltingText<Copy: View>: ViewModifier {
    let copy: Copy?
    @Environment(\.melting) private var melting
    @State private var near = false

    /// 端 (0) から depth (1) までの濃さ
    private typealias Stops = [(at: CGFloat, opacity: CGFloat)]
    private static var sharp: Stops { [(0, 0), (0.42, 0), (0.75, 1), (1, 1)] }
    /// ぼかす強さごとの写し。ガラスの奥へ沈むように、縁に近いものほど強くぼかし、細く薄くする。
    /// - thinning: 線を細くする回数
    private static var copies: [(radius: CGFloat, thinning: Int, stops: Stops)] {
        [(0.6, 2, [(0, 0), (0.26, 0), (0.42, 1), (0.75, 0), (1, 0)]),
         (1.4, 2, [(0, 0), (0.12, 0), (0.26, 1), (0.42, 0), (1, 0)]),
         (3, 1, [(0, 0.3), (0.12, 1), (0.26, 0), (1, 0)])]
    }

    func body(content: Content) -> some View {
        let inset = melting?.bottomInset ?? 0
        let melts = near && copy != nil && melting != nil
        content
            .mask {
                // 影や選択の色が切れないように、左右には広げておく
                if melts { band(Self.sharp, rest: 1) } else { Color.black.padding(-20) }
            }
            .overlay {
                if melts {
                    ZStack {
                        ForEach(Self.copies, id: \.radius) { blurred in
                            thinned(copy.blur(radius: blurred.radius), times: blurred.thinning)
                                .mask { band(blurred.stops, rest: 0) }
                                .blendMode(.plusLighter)
                        }
                    }
                    // 重ね塗りではなく足し合わせる (入れ替わる途中で文字が太く見えないように)
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .compositingGroup()
            .onGeometryChange(for: Bool.self) { proxy in
                guard let view = Self.visible(proxy, inset: inset) else { return false }
                let depth = Self.depth(in: view.height)
                return view.minY + depth > 0 && view.minY < proxy.size.height
                    || view.maxY - depth < proxy.size.height && view.maxY > 0
            } action: { near = $0 }
    }

    /// ぼかすと線の外へにじんで太く見えるので、自分自身で抜いて、薄いにじみを消し、濃い芯だけを残す
    @ViewBuilder
    private func thinned(_ blurred: some View, times: Int) -> some View {
        if times > 1 {
            blurred.mask { blurred.mask { blurred } }
        } else {
            blurred.mask { blurred }
        }
    }

    /// 端からこの距離までをぼかす。小さなパネルでは控えめにする
    nonisolated private static func depth(in height: CGFloat) -> CGFloat { min(46, height * 0.2) }

    /// 文章が見えている範囲 (この段落の座標)
    nonisolated private static func visible(_ proxy: GeometryProxy, inset: CGFloat) -> CGRect? {
        proxy.bounds(of: .scrollView).map {
            CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height + inset)
        }
    }

    /// 見えている範囲の上下の端に合わせた帯。段落が動いても、帯は画面に対して動かない
    private func band(_ stops: Stops, rest: CGFloat) -> some View {
        GeometryReader { proxy in
            let view = Self.visible(proxy, inset: melting?.bottomInset ?? 0) ?? .zero
            let depth = Self.depth(in: view.height)
            VStack(spacing: 0) {
                gradient(stops, rest: rest, amount: melting?.top ?? 0, from: .top).frame(height: depth)
                Color.black.opacity(rest)
                gradient(stops, rest: rest, amount: melting?.bottom ?? 0, from: .bottom).frame(height: depth)
            }
            .frame(width: proxy.size.width + 40, height: max(0, view.height))
            .offset(x: -20, y: view.minY)
        }
    }

    private func gradient(_ stops: Stops, rest: CGFloat, amount: CGFloat, from edge: UnitPoint) -> LinearGradient {
        LinearGradient(
            stops: stops.map { .init(color: .black.opacity(rest + ($0.opacity - rest) * amount), location: $0.at) },
            startPoint: edge, endPoint: edge == .top ? .bottom : .top)
    }
}

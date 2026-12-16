import SwiftUI

/// 原文と訳文の左右の同期スクロール。
/// 位置は「原文の何行目の、行内のどのあたりか」(行番号 + 割合) で表す。行の長さが左右で違っても、
/// 行ごとに合わせるのでずれが積み重ならない。操作している側に合わせてもう片方を動かす。
///
/// 合わせる基準の線は、いちばん上までスクロールしたときは画面の上端、いちばん下では画面の下端にあり、
/// その間はスクロールの進み具合に比例して動く。こうすると左右の長さが違っても、両方とも最初から最後まで表示できる。
///
/// 訳文は見えている付近の区画だけを描くので、位置は区画ごとに持つ。描いたことのある区画は測った高さ、
/// まだ描いていない区画は文字数から見積もった高さを使い、区画の上端を順に足して求める。
@MainActor
@Observable
final class ScrollSync {
    /// 訳文の 1 行の位置 (区画の上端からの距離)
    struct RowFrame: Equatable {
        var top: CGFloat
        var height: CGFloat
        var lines: Range<Double>
    }

    enum Side { case source, target }

    private struct ChunkInfo {
        var lines: Range<Double>
        var characters: Int
        /// 測った高さ (まだ描いていなければ nil)
        var height: CGFloat?
        var rows: [String: RowFrame] = [:]
        var sortedRows: [RowFrame]?
    }

    /// 左右に並べているときだけ同期する
    @ObservationIgnored var enabled = true

    /// 訳文側をスクロールしてほしい位置。serial が変わったら訳文の View がスクロールする
    private(set) var targetRequestY: CGFloat = 0
    private(set) var targetRequestSerial = 0

    /// 原文側の今の位置と、原文側を動かす処理 (入力欄が登録する)
    @ObservationIgnored var sourcePosition: (() -> Double?)?
    @ObservationIgnored var scrollSource: ((Double) -> Void)?

    @ObservationIgnored private var chunks: [ChunkInfo] = []
    /// 最後に測った区画とその上端 (実際の位置)。ほかの区画の上端はここから高さを足し引きして求める
    @ObservationIgnored private var reference: (chunk: Int, top: CGFloat)?
    /// 区画の上端と高さ (chunks と reference から求めたもの)
    @ObservationIgnored private var layoutCache: [(top: CGFloat, height: CGFloat)]?
    @ObservationIgnored private var targetTop: CGFloat = 0
    @ObservationIgnored private var targetViewport: CGFloat = 0
    @ObservationIgnored private var targetContent: CGFloat = 0
    @ObservationIgnored private var lastDriver: Side = .source
    /// 自分で動かした側のスクロールの通知は、少しの間無視する (左右が互いに反応し続けないように)
    @ObservationIgnored private var ignoreSourceUntil = Date.distantPast
    @ObservationIgnored private var ignoreTargetUntil = Date.distantPast
    @ObservationIgnored private var resyncScheduled = false
    private static let quietPeriod: TimeInterval = 0.3
    /// 訳文の上の余白 (最初の区画の上端の見積もり)
    static let topPadding: CGFloat = 16
    /// まだ何も測っていないときの、原文 1 文字あたりの訳文の高さの見積もり
    private static let defaultHeightPerCharacter: CGFloat = 0.5

    // MARK: - 訳文の区画

    /// 訳文の区画を設定し直す (新しい訳文のとき)
    func configure(_ chunks: [(lines: Range<Double>, characters: Int)]) {
        self.chunks = chunks.map { ChunkInfo(lines: $0.lines, characters: $0.characters) }
        reference = nil
        layoutCache = nil
    }

    /// 区画の位置を測った (訳文の ScrollView の内容の座標)
    func setChunk(_ index: Int, top: CGFloat, height: CGFloat) {
        guard chunks.indices.contains(index) else { return }
        guard chunks[index].height != height || reference?.chunk != index || reference?.top != top else { return }
        chunks[index].height = height
        reference = (index, top)
        layoutCache = nil
        layoutChanged()
    }

    /// 区画の中の行の位置を測った
    func setRow(chunk index: Int, id: String, frame: RowFrame) {
        guard chunks.indices.contains(index), chunks[index].rows[id] != frame else { return }
        chunks[index].rows[id] = frame
        chunks[index].sortedRows = nil
        layoutChanged()
    }

    /// 区画に今ある行だけを残す (行の分け方が変わったとき)
    func retainRows(chunk index: Int, ids: Set<String>) {
        guard chunks.indices.contains(index) else { return }
        let before = chunks[index].rows.count
        chunks[index].rows = chunks[index].rows.filter { ids.contains($0.key) }
        if chunks[index].rows.count != before { chunks[index].sortedRows = nil }
    }

    // MARK: - 原文側から

    /// 原文の入力欄がスクロールされた
    func sourceDidScroll() {
        guard enabled, Date() >= ignoreSourceUntil else { return }
        lastDriver = .source
        syncTargetToSource()
    }

    private func syncTargetToSource() {
        guard enabled, let position = sourcePosition?(), let anchor = targetY(for: position) else { return }
        let y = Self.offset(forAnchor: anchor, viewport: targetViewport, content: targetContent)
        guard abs(y - targetTop) > 0.5 else { return }
        ignoreTargetUntil = Date().addingTimeInterval(Self.quietPeriod)
        targetTop = y
        targetRequestY = y
        targetRequestSerial += 1
    }

    // MARK: - 訳文側から

    /// 訳文がスクロールされた
    func targetDidScroll(top: CGFloat, viewport: CGFloat, content: CGFloat) {
        let resized = viewport != targetViewport || content != targetContent
        targetTop = top
        targetViewport = viewport
        targetContent = content
        if resized { layoutChanged() }
        guard enabled, Date() >= ignoreTargetUntil, !resized else { return }
        lastDriver = .target
        let anchor = Self.anchor(offset: top, viewport: viewport, content: content)
        guard let position = sourceLine(atTargetY: anchor) else { return }
        ignoreSourceUntil = Date().addingTimeInterval(Self.quietPeriod)
        scrollSource?(position)
    }

    /// 原文に合わせていたなら、訳文の高さが変わったときに合わせ直す (まとめて 1 回)
    private func layoutChanged() {
        guard lastDriver == .source, !resyncScheduled else { return }
        resyncScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.resyncScheduled = false
            if self.lastDriver == .source { self.syncTargetToSource() }
        }
    }

    // MARK: - 位置の変換

    /// 区画の上端と高さ。測っていない区画の高さは、測った区画の 1 文字あたりの高さから見積もる
    private var layout: [(top: CGFloat, height: CGFloat)] {
        if let layoutCache { return layoutCache }
        var measuredHeight: CGFloat = 0
        var measuredCharacters = 0
        for chunk in chunks {
            if let height = chunk.height {
                measuredHeight += height
                measuredCharacters += chunk.characters
            }
        }
        let perCharacter = measuredCharacters > 0 ? measuredHeight / CGFloat(measuredCharacters) : Self.defaultHeightPerCharacter
        let heights = chunks.map { $0.height ?? max(CGFloat($0.characters) * perCharacter, 24) }

        var tops = [CGFloat](repeating: 0, count: chunks.count)
        if let reference, chunks.indices.contains(reference.chunk) {
            tops[reference.chunk] = reference.top
            var index = reference.chunk + 1
            while index < chunks.count { tops[index] = tops[index - 1] + heights[index - 1]; index += 1 }
            index = reference.chunk - 1
            while index >= 0 { tops[index] = tops[index + 1] - heights[index]; index -= 1 }
        } else if !chunks.isEmpty {
            tops[0] = Self.topPadding
            for index in 1..<chunks.count { tops[index] = tops[index - 1] + heights[index - 1] }
        }
        let result = Array(zip(tops, heights))
        layoutCache = result
        return result
    }

    private func sortedRows(_ index: Int) -> [RowFrame] {
        if let sorted = chunks[index].sortedRows { return sorted }
        let sorted = chunks[index].rows.values.sorted { $0.top < $1.top }
        chunks[index].sortedRows = sorted
        return sorted
    }

    /// 訳文の y にある原文の位置
    func sourceLine(atTargetY y: CGFloat) -> Double? {
        let layout = layout
        guard let first = layout.first, let last = layout.last, let lastLines = chunks.last?.lines else { return nil }
        if y < first.top { return Self.positionBeforeFirst(y: y, firstTop: first.top) }
        let lastBottom = last.top + last.height
        if y >= lastBottom {
            return Self.positionAfterLast(
                y: y, lastBottom: lastBottom, lastLine: lastLines.upperBound, content: max(targetContent, lastBottom))
        }
        // 上端が y 以下の最後の区画 (二分探索)
        var low = 0, high = layout.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if layout[mid].top <= y { low = mid } else { high = mid - 1 }
        }
        let chunk = chunks[low]
        let offset = y - layout[low].top
        if let row = sortedRows(low).last(where: { $0.top <= offset }), offset < row.top + row.height {
            return Self.interpolate(row.lines, (offset - row.top) / max(row.height, 1))
        }
        return Self.interpolate(chunk.lines, offset / max(layout[low].height, 1))
    }

    /// 原文の位置に対応する訳文の y
    func targetY(for position: Double) -> CGFloat? {
        let layout = layout
        guard let first = layout.first, let last = layout.last, let lastLines = chunks.last?.lines else { return nil }
        if position < 0 { return Self.yBeforeFirst(position: position, firstTop: first.top) }
        guard position < lastLines.upperBound else {
            let lastBottom = last.top + last.height
            return Self.yAfterLast(
                position: position, lastBottom: lastBottom, lastLine: lastLines.upperBound,
                content: max(targetContent, lastBottom))
        }
        // 原文の範囲が position を含む区画 (二分探索)
        var low = 0, high = chunks.count - 1
        while low < high {
            let mid = (low + high) / 2
            if chunks[mid].lines.upperBound > position { high = mid } else { low = mid + 1 }
        }
        let top = layout[low].top
        if let row = sortedRows(low).first(where: { $0.lines.upperBound > position }), row.lines.lowerBound <= position {
            return top + row.top + Self.fraction(of: position, in: row.lines) * row.height
        }
        return top + Self.fraction(of: position, in: chunks[low].lines) * layout[low].height
    }

    private static func interpolate(_ lines: Range<Double>, _ fraction: CGFloat) -> Double {
        lines.lowerBound + Double(min(max(fraction, 0), 1)) * (lines.upperBound - lines.lowerBound)
    }

    private static func fraction(of position: Double, in lines: Range<Double>) -> CGFloat {
        let width = lines.upperBound - lines.lowerBound
        guard width > 0 else { return 0 }
        return CGFloat(min(max((position - lines.lowerBound) / width, 0), 1))
    }

    /// 最初の行より上 (余白) は -1..<0 で表し、左右の余白どうしを合わせる
    static func positionBeforeFirst(y: CGFloat, firstTop: CGFloat) -> Double {
        guard firstTop > 0 else { return 0 }
        return Double(max(y - firstTop, -firstTop) / firstTop)
    }

    static func yBeforeFirst(position: Double, firstTop: CGFloat) -> CGFloat {
        firstTop * CGFloat(1 + max(position, -1))
    }

    /// 最後の行より下 (余白) は 行数..<行数+1 で表し、左右の下の余白どうしを合わせる
    static func positionAfterLast(y: CGFloat, lastBottom: CGFloat, lastLine: Double, content: CGFloat) -> Double {
        let padding = content - lastBottom
        guard padding > 0 else { return lastLine }
        return lastLine + Double(min(y - lastBottom, padding) / padding)
    }

    static func yAfterLast(position: Double, lastBottom: CGFloat, lastLine: Double, content: CGFloat) -> CGFloat {
        lastBottom + CGFloat(min(max(position - lastLine, 0), 1)) * max(content - lastBottom, 0)
    }

    /// スクロール位置 (表示の上端) から基準の線の位置へ。上端では画面の上端、下端では画面の下端になる
    static func anchor(offset: CGFloat, viewport: CGFloat, content: CGFloat) -> CGFloat {
        let maxOffset = content - viewport
        guard maxOffset > 0 else { return 0 }
        return min(max(offset, 0), maxOffset) * content / maxOffset
    }

    /// 基準の線の位置からスクロール位置へ (anchor の逆)
    static func offset(forAnchor anchor: CGFloat, viewport: CGFloat, content: CGFloat) -> CGFloat {
        let maxOffset = content - viewport
        guard maxOffset > 0, content > 0 else { return 0 }
        return min(max(anchor * maxOffset / content, 0), maxOffset)
    }
}

/// 訳文を行ごとに並べ、ScrollSync で原文と同期してスクロールする。
/// 見えている付近の区画だけを描き、画面に入った区画を TranslationDocument に伝える (API ならそこだけ訳す)
@available(macOS 15, iOS 18, *)
struct SyncedTranslationScroll: View {
    let document: TranslationDocument
    let sync: ScrollSync
    /// 下に浮かせたボタンの列の分、文章を下まで送れるようにする余白
    var bottomInset: CGFloat = 0
    /// 指でスクロールし始めたとき (内容の高さ, 表示領域の高さ)
    var onUserScroll: (CGFloat, CGFloat) -> Void = { _, _ in }
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(document.chunks) { chunk in
                    SyncedChunkView(document: document, index: chunk.id, sync: sync)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                            sync.setChunk(chunk.id, top: frame.minY, height: frame.height)
                        }
                        .onAppear { document.appeared(chunk.id) }
                        .onDisappear { document.disappeared(chunk.id) }
                }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, ScrollSync.topPadding)
            .coordinateSpace(name: Self.space)
        }
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .softBottomEdge()
        .scrollPosition($position)
        .onUserScroll(onUserScroll)
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
            sync.targetDidScroll(
                top: geometry.visibleRect.minY, viewport: geometry.visibleRect.height,
                content: geometry.contentSize.height)
        }
        .onChange(of: sync.targetRequestSerial) {
            position.scrollTo(y: sync.targetRequestY)
        }
        .onChange(of: ObjectIdentifier(document), initial: true) {
            sync.configure(document.chunks.map { ($0.sourceLines, $0.source.count) })
        }
    }

    private static let space = "translation"
}

/// 訳文の 1 区画。この区画の訳文が変わったときだけ作り直される
@available(macOS 15, iOS 18, *)
private struct SyncedChunkView: View {
    let document: TranslationDocument
    let index: Int
    let sync: ScrollSync

    var body: some View {
        let rows = document.rows(for: index)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                rowView(row)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                        sync.setRow(chunk: index, id: row.id,
                                    frame: .init(top: frame.minY, height: frame.height, lines: row.sourceLines))
                    }
            }
        }
        .coordinateSpace(name: space)
        .onChange(of: rows.map(\.id), initial: true) { _, ids in
            sync.retainRows(chunk: index, ids: Set(ids))
        }
    }

    private var space: String { "chunk-\(index)" }

    private func rowView(_ row: TranslationDocument.Row) -> some View {
        text(row)
            .textSelection(.enabled)
            .meltsAtEdges { text(row) }
    }

    private func text(_ row: TranslationDocument.Row) -> some View {
        Group {
            if let rich = row.rich, !rich.characters.isEmpty {
                Text(rich)
            } else {
                // 空行も 1 行分の高さを取る
                Text(row.text.isEmpty ? " " : row.text)
                    .font(.system(size: 20))
            }
        }
        .foregroundStyle(row.translated ? .primary : .tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

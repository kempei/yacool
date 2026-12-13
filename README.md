# Yaku

DeepL のような 2 ペイン UI で翻訳する Mac / iPhone 用アプリ。
翻訳は端末内の PLaMo 3 Translate (GGUF) を llama.cpp で動かすか、PLaMo API を使うかを選べる。翻訳の仕組みと品質担保は
[jammaru/sakutto](https://github.com/jammaru/sakutto) (MIT) を参考に Swift へ移植した。

## ダウンロード (Mac)

**[最新版をダウンロード](https://github.com/kempei/yaku/releases/latest)** (macOS 14 以降、Apple Silicon / Intel)

- Releases のページから `Yaku-<版>.dmg` を取り、開いて Yaku を「アプリケーション」にドラッグする。Apple の公証済み。
- 初回起動時に翻訳モデル (PLaMo 3 Translate) を Hugging Face からダウンロードする。モデルは DMG に含まれない。
- iPhone 版は配布していない。下の手順でビルドする。

## ビルド

```sh
brew install xcodegen cmake
scripts/build-llama-xcframework.sh   # llama.cpp b13171 から Vendor/llama.xcframework を作る (iOS シミュレータ対応)
xcodegen generate
open Yaku.xcodeproj
```

- Mac はアドホック署名でそのまま動く。iPhone 実機では Signing & Capabilities で自分のチームを選ぶ。
- 公式リリースの llama.xcframework には iOS シミュレータ用スライスが無いため、スクリプトで自前ビルドしている。

## 構成

| パス | 内容 |
| --- | --- |
| `Sources/Models/ModelCatalog.swift` | モデル一覧。URL はコミット固定、サイズと SHA-256 も固定 (sakutto の catalog と同じ公式リビジョン) |
| `Sources/Models/ModelStore.swift` | ダウンロード (進捗・中断からの再開)・サイズ / GGUF / SHA-256 検証・選択・カスタムモデル |
| `Sources/Engine/LlamaEngine.swift` | llama.cpp ラッパー。貪欲法 (temperature 0)、停止トークン、ストリーミング |
| `Sources/Translation/PFML3.swift` | PLaMo の PFML3 プロンプト (言語・文体・用語集・コンテキスト) |
| `Sources/Translation/TextSanitizer.swift` | 入力の NFC 化・不可視文字除去、出力の暴走した不可視文字除去 |
| `Sources/Translation/QualityGuard.swift` | 繰り返し暴走・不可視文字暴走の検出、トークン予算 |
| `Sources/Translation/Segmenter.swift` | 段落ごと・600 文字程度の文単位ピースに分割 |
| `Sources/Translation/Chunker.swift` | 長い文章を 2,000 文字程度の区画に分ける (行の切れ目で、できれば空行の直後で切る) |
| `Sources/Translation/TranslationDocument.swift` | 区画ごとに訳す。端末内は全部、API は表示している区画と 1 区画先だけを訳す |
| `Sources/Translation/TranslationEngine.swift` | 翻訳方法 (端末内 / PLaMo API) と用途 (テキスト翻訳 / クイック翻訳) |
| `Sources/Translation/PlamoAPI.swift` | PLaMo API のクライアントと、API で訳す `APITranslator` |
| `Sources/Translation/Translator.swift` | 生成 → 品質判定 → 予算を増やして再試行 → 強い整形で再試行 → だめなら原文のまま |
| `Sources/Rich/InlineMarkup.swift` | 書式付きの原文を `<i1>…</i1>` の印付きの行に変換し、訳文の印から書式を戻す (sakutto の placeholder と同じ方式) |
| `Sources/Rich/RichText.swift` | HTML / Web アーカイブ / RTF の読み込みと書式の正規化、書式付きでのコピー |
| `Sources/Mac/` | クイック翻訳 (ショートカットキー・画面の文章の読み取り・浮かぶ訳文ウインドウ) |
| `Sources/Views/SourceTextView.swift` | 原文の入力欄。「書式を保持」のオン・オフでペーストの扱いを切り替える |

## 書式付きのペースト

入力欄の下の「書式を保持」をオンにすると、HTML やリッチテキストを太字・斜体・リンク・見出し・箇条書きなどの書式付きで貼り付け、訳文も同じ書式で表示する。
書式の箇所は `<iN>` の印にしてモデルに渡し、訳文の印が崩れていたらそのピースだけ印なしで訳し直す。オフならテキストだけを貼る。

## クイック翻訳 (Mac のみ)

⌃Y (設定で変更可) を押すと、前面のアプリに表示されている文章を読み取り、手前に浮かぶ小さなウインドウに訳文を表示する。

- 読む順番: 選択している文字列 (アドレスバーなど 1 行の入力欄の選択は除く) → Web の表示部分 (ブラウザのページ、メールの本文など。いちばん長いもの) → ウインドウ内のテキスト欄や文字。
- 読み取りはアクセシビリティ API (`Sources/Mac/ScreenTextReader.swift`)。Chromium 系のブラウザには `AXEnhancedUserInterface` でツリーを作るよう頼む。
- ショートカットは Carbon の `RegisterEventHotKey` (`Sources/Mac/HotKey.swift`) で、許可は不要。文章を読むためにアクセシビリティの許可が必要。
- 他のアプリの画面を読むため、Mac 版は App Sandbox を使わない。データは `~/Library/Application Support/com.iga-network.yaku/` に置き、以前のサンドボックス版のモデルと設定は初回起動時に移す。
- アクセシビリティの許可がビルドし直しで外れないよう、Mac 版も開発用証明書 (チーム 3DMS3A7V3B) で署名する。
- メイン画面とクイック翻訳が同時に翻訳しても壊れないよう、`LlamaEngine` は生成を 1 つずつ順番に行う。

## モデルの切り替え

- 初回起動時に `plamo-3-translate-0.8b-Q4_K_M.gguf` をダウンロードして Application Support/Models に保存する (iCloud バックアップ対象外)。
- 設定 → モデルで 2B 版のダウンロードや切り替えができる。
- 新しいモデルは `ModelCatalog.builtIn` に追記するか、設定画面の「URL からモデルを追加」で GGUF の URL を指定する。
  プロンプト形式が違うモデルは `PromptFormat` にケースを足して `PromptBuilder` を実装する。

## PLaMo API

- 設定 → 翻訳方法で、用途ごと (テキスト翻訳・クイック翻訳) に既定の翻訳方法を選ぶ。メイン画面ではヘッダーのバッジ、クイック翻訳ではパネル下のメニューでその場で切り替えられる。
- API キーは設定 → 翻訳方法 → PLaMo API で入力する。短い文を訳して接続を確かめてから、端末のキーチェーンに保存する (端末ごとに入力が必要)。
- `POST https://api.platform.preferredai.jp/v1/chat/completions` に `plamo-3.0-translate` 系のモデルを指定し、原文を user メッセージ、言語・文体・用語集を `chat_template_kwargs` で渡してストリーミングで受け取る。
- 文字数の上限はない。文章は 2,000 文字程度の区画に分け、表示している区画と 1 区画先 (先読み) だけを API に送る。スクロールして区画が見えたら、その区画を訳す。見ないまま終わった部分には料金がかからない。全部訳したいときは「すべて翻訳」を押す (コピーや入れ替えでは、まだ訳していない区画は原文のまま)。
- 1 区画は改行・字下げ・`<iN>` の書式の印を保ったまま 1 回で送る (API はこれらを保って訳す)。書式付きの原文で行の数や印がずれたときだけ 1 行ずつ訳し直す。
- 失敗 (利用の上限・通信エラーなど) したら続けて送らずに止め、「再試行」で再開する。
- 既定のモデルはお試し版の `plamo-3.0-translate-trial` (2027-01-31 まで無料)。期間が過ぎたら自動で `plamo-3.0-translate` を使う。
- 料金の目安: API の応答の最後に入る使用量 (入力・出力のトークン数) を記録し、通常版 `plamo-3.0-translate` の Standard プランの単価 (100 万トークンあたり入力 60 円・出力 250 円、税抜、2026-12 時点) で計算して表示する。お試し版を使っていても通常版の単価で計算する参考値。アプリを起動してからの分と、月ごと (日本時間で区切る) の累計を UserDefaults に保存する。入力を直して途中で止めた翻訳は使用量が返らないので、それまでの実測の「1 文字あたりのトークン数」から見積もる。単価は `PlamoPricing` (`Sources/Translation/PlamoUsage.swift`)。
- お試し版のモデルは、無料プランでも送った文章と訳文が学習に使われない。無料プランで通常版を使うと学習に使われることがある (設定画面にも注意書きを出している)。

## ファイルの翻訳 (Mac)

PDF・Word (.docx)・PowerPoint (.pptx) を訳して、同じフォルダに「名前_ja.拡張子」(翻訳先が英語なら `_en`) として保存する。⌘O・ヘッダーの「ファイルを翻訳」・ウインドウへのドロップで始める。翻訳方法はメイン画面で選んでいるもの (端末内のモデル / PLaMo API) を使う。

- **Word・PowerPoint** (`Sources/Mac/Files/OfficeFile.swift`): ZIP を展開して XML の段落 (`w:p` / `a:p`) の文字だけを訳文に置き換える。表・図・段落の書式はそのまま。太字やリンクなど書式の違う部分は `<iN>` の印でモデルに渡し、訳文でも同じ書式のランに戻す。タブ・改行・図の前後は別々に訳す。対象は本文・ヘッダー・フッター・脚注 (Word)、スライドとノート (PowerPoint)。
- **PDF**: [PdfCraft](https://github.com/storytold/pdfcraft) の `pdfcraft-cli` があればそれを使い、なければ PDFKit で描く。
  - **PdfCraft あり** (`Sources/Mac/Files/PdfCraftPDFFile.swift`, `PdfCraft.swift`): `pdfcraft-cli mcp` を起動し、`text_paragraphs` で段落を読み、`text_edit` で段落の文字を描く命令そのものを訳文に書き換える。背景・文字の色・位置は残り、元の文章はファイルから消える。日本語の字形は PdfCraft の配布版に入っているフォントから補う。描けない文字 (絵文字など) で断られたらその文字を除いてやり直し、それでも断られた段落だけ下の方法で描く。`run --script` は 1 か所失敗すると後を全部止めるので、1 つずつ結果を受け取れる MCP で呼ぶ。
  - **PdfCraft なし** (`Sources/Mac/Files/PDFFile.swift`): 近い行を段落にまとめ、元のページの上でその場所を白く塗って訳文を描く。収まらないときは文字を小さくする。元の文字はページの中に残る (見えないが検索・コピーには出る)。
  - `pdfcraft-cli` は、設定の「一般 → PDF の翻訳」の「入れる」で、GitHub の最新版の `pdfcraft-cli-<版>-macos-universal.zip` を `~/Library/Application Support/Yaku/PdfCraft/` に入れる (`PdfCraftInstaller.swift`)。配布元の SHA256SUMS.txt と照らし、開発元 (Team ID DJ6XS33FX8) の Developer ID 署名を確かめてから入れる。PdfCraft.app (DMG) にはコマンドが入っていないので使えない。探す順は、環境変数 `YAKU_PDFCRAFT_CLI`、設定で選んだ場所、Yaku が入れた場所、`/opt/homebrew/bin` など。アプリには同梱しない (展開すると 200 MB ほどある)。
  - 画像だけの PDF やパスワード付きの PDF は訳せない。

## 長い文章

文字数の上限はない。端末内のモデルでも区画に分けて上から順に訳し、スクロールした先の区画を優先する。まだ訳していない区画は原文を薄く表示する。

原文と訳文を左右に並べているときは、片方をスクロールするともう片方が同じ段落まで動く (`Sources/Views/ScrollSync.swift`)。位置は「原文の何行目の、行内のどのあたりか」で表し、行ごとに合わせるので訳文の長さが原文と違ってもずれが積み重ならない。合わせる基準の線は、いちばん上では画面の上端、いちばん下では画面の下端にあり、その間はスクロールの進み具合に比例して動く (左右で速さを変えて動く) ので、長さが違っても両方とも最後まで表示できる。訳文の行数が原文とそろわない区画 (生成途中など) は区画全体で合わせる。訳文は見えている付近の区画だけを描き、行の位置は区画ごとに持って二分探索で引く (50 万文字でも重くならない)。まだ描いていない区画の高さは文字数から見積もるので、非常に長い文章で端まで一気に飛ぶと、少し手前で止まることがある (もう一度スクロールすると端まで行く)。macOS 15 / iOS 18 以降のみ (それより前の OS では同期しない)。上下に並べているときは同期しない。

## アイコン

`Resources/AppIcon.icon` は Icon Composer 形式 (Liquid Glass 対応)。アプリ名にちなんだ横向きのヤクを、図鑑の挿絵のような線画 (グレースケール) で描いたもの。
毛並みは固定シードの乱数で引いた線なので毎回同じ絵になる。SVG は `swift scripts/make-app-icon.swift Resources/AppIcon.icon/Assets` で生成する。
色やガラス効果は Icon Composer で `AppIcon.icon` を開いて調整できる。

## 配布用の DMG (Mac)

`scripts/make-dmg.sh` で、Developer ID で署名して Apple の公証を受けた DMG を `.build/release/Yaku-<版>.dmg` に作る (SHA-256 も `.sha256` に書く)。版は `project.yml` の `MARKETING_VERSION`。できた DMG を GitHub の Releases に置く。モデルは DMG に入れず、アプリが初回起動時にダウンロードする。

前もって一度だけ用意する:

1. **Developer ID Application 証明書**: Xcode → Settings → Accounts → チーム → Manage Certificates → + → Developer ID Application (Apple Developer Program のアカウント所有者だけが作れる)。
2. **公証用の認証情報**: [appleid.apple.com](https://appleid.apple.com) でアプリ用パスワードを作り、ターミナルで次を実行してキーチェーンに保存する (パスワードは聞かれたときに入力する)。

   ```sh
   xcrun notarytool store-credentials yaku-notary --apple-id <Apple ID> --team-id 3DMS3A7V3B
   ```

`SKIP_NOTARIZE=1 scripts/make-dmg.sh` は署名と公証をせずに DMG を作る (中身を確かめるため。配布には使わない)。iPhone 版は DMG では配れない (App Store / TestFlight)。

## テスト

```sh
xcodebuild -project Yaku.xcodeproj -scheme Yaku -destination 'platform=macOS' test
```

`RealModelTests` は Mac のアプリコンテナにモデルがダウンロード済みのときだけ実モデルで翻訳する。
`PdfCraftTests` は `pdfcraft-cli` が見つかるときだけ動く。入れていなければ `TEST_RUNNER_YAKU_PDFCRAFT_CLI=/path/to/pdfcraft-cli xcodebuild … test` のように場所を渡す。
`PlamoAPILiveTests` はリポジトリ直下の `.env` に `PLAMO_API_KEY=…` があるときだけ実際の API (お試し版のモデル) で翻訳する。`.env` はコミットしない。

## ライセンス

- コード: MIT License (`LICENSE`)。sakutto (MIT) の移植部分を含む。`Resources/Licenses/` を参照。
- PLaMo のモデル (GGUF) はこのリポジトリに含まない。アプリが Hugging Face の公式リビジョンからダウンロードする。モデルの利用には PLaMo Community License が適用される。
- PdfCraft: 同梱しない。設定から配布元の `pdfcraft-cli` (MIT または Apache-2.0) をダウンロードして使う。
- PLaMo 3 Translate: PLaMo Community License (Preferred Networks, Inc.)。Built with PLaMo.
- llama.cpp: MIT。

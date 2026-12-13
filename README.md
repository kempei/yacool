# Yaku

原文と訳文を左右に並べて翻訳する Mac / iPhone 用アプリです。
翻訳は、端末内の PLaMo 3 Translate (GGUF) を llama.cpp で動かすか、PLaMo API を使うかを選べます。

![Yaku のデモ: 端末内での翻訳、PLaMo API での翻訳と料金の目安、ほかのアプリからのクイック翻訳、PDF のファイル翻訳](docs/demo.gif)

- **オフラインで翻訳できる**: 最初にモデルをダウンロードすれば、テキストもファイルもネットにつながずに訳せます。文章が端末の外に出ません。
- **必要なときだけ高品質な API を使える**: 自分の PLaMo API キーを設定すると、より高品質な API で訳せます。月額の契約はなく、使った分だけの従量課金です。料金の目安はアプリに表示し、画面に表示した部分だけを送るので、無駄な料金がかかりません。
- **どのアプリからでも翻訳できる (Mac)**: ショートカットキー (⌃Y) を押すと、前面のアプリで読んでいる文章や選んだ文字列をその場で訳します。
- **ファイルを見た目のまま翻訳できる (Mac)**: PDF・Word・PowerPoint を、表・図・書式を保ったまま訳して保存します (PDF は、無料の [PdfCraft](https://github.com/storytold/pdfcraft) をアプリの設定から入れると、背景を残したまま文字だけを書き換えます)。
- **書式や長さを気にしなくてよい**: 太字・リンク・箇条書きなどの書式を保ったまま訳します。文字数の上限もありません。
- **無料でアカウントも要らない**: 広告も登録もなく、ソースコードは MIT ライセンスで公開しています。

## ダウンロード (Mac)

**[最新版をダウンロード](https://github.com/kempei/yaku/releases/latest)** (macOS 14 以降、Apple Silicon / Intel)

- Releases のページから `Yaku-<版>.dmg` をダウンロードして開き、Yaku を「アプリケーション」にドラッグしてください。Apple の公証を受けています。
- 初回起動時に翻訳モデル (PLaMo 3 Translate) を Hugging Face からダウンロードします。モデルは DMG に含まれていません。
- iPhone 版は配布していません。下の手順でビルドしてください。

## ビルド

```sh
brew install xcodegen cmake
scripts/build-llama-xcframework.sh   # llama.cpp b13171 から Vendor/llama.xcframework を作る (iOS シミュレータ対応)
xcodegen generate
open Yaku.xcodeproj
```

- Mac はアドホック署名のままで動きます。iPhone 実機では Signing & Capabilities で自分のチームを選んでください。
- 公式リリースの llama.xcframework には iOS シミュレータ用のスライスが無いため、スクリプトで自前ビルドしています。

## 構成

| パス | 内容 |
| --- | --- |
| `Sources/Models/ModelCatalog.swift` | モデル一覧。URL はコミット固定、サイズと SHA-256 も固定 (Hugging Face の公式リビジョン) |
| `Sources/Models/ModelStore.swift` | ダウンロード (進捗・中断からの再開)・サイズ / GGUF / SHA-256 検証・選択・カスタムモデル |
| `Sources/Engine/LlamaEngine.swift` | llama.cpp ラッパー。貪欲法 (temperature 0)、停止トークン、ストリーミング |
| `Sources/Translation/PFML3.swift` | PLaMo の PFML3 プロンプト (言語・文体・用語集・コンテキスト) |
| `Sources/Translation/TextSanitizer.swift` | 入力の NFC 化・不可視文字の除去、出力の暴走した不可視文字の除去 |
| `Sources/Translation/QualityGuard.swift` | 繰り返しの暴走・不可視文字の暴走の検出、トークン予算 |
| `Sources/Translation/Segmenter.swift` | 段落ごと・600 文字程度の文単位のピースへの分割 |
| `Sources/Translation/Chunker.swift` | 長い文章を 2,000 文字程度の区画に分けます (行の切れ目で、できれば空行の直後で切ります) |
| `Sources/Translation/TranslationDocument.swift` | 区画ごとに訳します。端末内では全部を、API では表示している区画と 1 区画先だけを訳します |
| `Sources/Translation/TranslationEngine.swift` | 翻訳方法 (端末内 / PLaMo API) と用途 (テキスト翻訳 / クイック翻訳) |
| `Sources/Translation/PlamoAPI.swift` | PLaMo API のクライアントと、API で訳す `APITranslator` |
| `Sources/Translation/Translator.swift` | 生成 → 品質判定 → 予算を増やして再試行 → 強い整形で再試行 → だめなら原文のまま |
| `Sources/Rich/InlineMarkup.swift` | 書式付きの原文を `<i1>…</i1>` の印付きの行に変換し、訳文の印から書式を戻します |
| `Sources/Rich/RichText.swift` | HTML / Web アーカイブ / RTF の読み込みと書式の正規化、書式付きでのコピー |
| `Sources/Mac/` | クイック翻訳 (ショートカットキー・画面の文章の読み取り・浮かぶ訳文ウインドウ) |
| `Sources/Views/SourceTextView.swift` | 原文の入力欄。「書式を保持」のオン・オフでペーストの扱いを切り替えます |

## 書式付きのペースト

入力欄の下の「書式を保持」をオンにすると、HTML やリッチテキストを太字・斜体・リンク・見出し・箇条書きなどの書式付きで貼り付け、訳文も同じ書式で表示します。
書式の箇所は `<iN>` の印にしてモデルに渡し、訳文の印が崩れていたら、そのピースだけ印なしで訳し直します。オフのときはテキストだけを貼り付けます。

## クイック翻訳 (Mac のみ)

⌃Y (設定で変更できます) を押すと、前面のアプリに表示されている文章を読み取り、手前に浮かぶ小さなウインドウに訳文を表示します。

- 読む順番: 選択している文字列 (アドレスバーなど 1 行の入力欄の選択は除きます) → Web の表示部分 (ブラウザのページ、メールの本文など。いちばん長いもの) → ウインドウ内のテキスト欄や文字。
- 読み取りにはアクセシビリティ API (`Sources/Mac/ScreenTextReader.swift`) を使います。Chromium 系のブラウザには、`AXEnhancedUserInterface` でツリーを作るよう頼みます。
- ショートカットは Carbon の `RegisterEventHotKey` (`Sources/Mac/HotKey.swift`) で登録するので、許可は要りません。文章を読むにはアクセシビリティの許可が必要です。
- 他のアプリの画面を読むため、Mac 版は App Sandbox を使っていません。データは `~/Library/Application Support/com.iga-network.yaku/` に置き、以前のサンドボックス版のモデルと設定は初回起動時に移します。
- ビルドし直してもアクセシビリティの許可が外れないよう、Mac 版も開発用証明書 (チーム 3DMS3A7V3B) で署名しています。
- メイン画面とクイック翻訳が同時に翻訳しても壊れないよう、`LlamaEngine` は生成を 1 つずつ順番に行います。

## モデルの切り替え

- 初回起動時に `plamo-3-translate-0.8b-Q4_K_M.gguf` をダウンロードし、Application Support/Models に保存します (iCloud バックアップの対象外)。
- 設定 → モデルで、2B 版のダウンロードや切り替えができます。
- 新しいモデルを使うには、`ModelCatalog.builtIn` に追記するか、設定画面の「URL からモデルを追加」で GGUF の URL を指定します。
  プロンプト形式が違うモデルは、`PromptFormat` にケースを足して `PromptBuilder` を実装してください。

## PLaMo API

- 設定 → 翻訳方法で、用途ごと (テキスト翻訳・クイック翻訳) に既定の翻訳方法を選べます。メイン画面ではヘッダーのバッジで、クイック翻訳ではパネルの下のメニューで、その場で切り替えられます。
- API キーは、設定 → 翻訳方法 → PLaMo API で入力します。短い文を訳して接続を確かめてから、端末のキーチェーンに保存します (端末ごとに入力が必要です)。
- `POST https://api.platform.preferredai.jp/v1/chat/completions` に `plamo-3.0-translate` 系のモデルを指定し、原文を user メッセージ、言語・文体・用語集を `chat_template_kwargs` で渡して、ストリーミングで受け取ります。
- 文字数の上限はありません。文章を 2,000 文字程度の区画に分け、表示している区画と 1 区画先 (先読み) だけを API に送ります。スクロールして区画が見えたら、その区画を訳します。見ないまま終わった部分には料金がかかりません。全部訳したいときは「すべて翻訳」を押してください (コピーや入れ替えでは、まだ訳していない区画は原文のままです)。
- 1 区画は、改行・字下げ・`<iN>` の書式の印を保ったまま 1 回で送ります (API はこれらを保って訳します)。書式付きの原文で行の数や印がずれたときだけ、1 行ずつ訳し直します。
- 失敗したとき (利用の上限・通信エラーなど) は続けて送らずに止め、「再試行」で再開します。
- 既定のモデルはお試し版の `plamo-3.0-translate-trial` (2027-01-31 まで無料) です。期間が過ぎたら、自動で `plamo-3.0-translate` を使います。
- 料金の目安: API の応答の最後に入る使用量 (入力・出力のトークン数) を記録し、通常版 `plamo-3.0-translate` の Standard プランの単価 (100 万トークンあたり入力 60 円・出力 250 円、税抜、2026-12 時点) で計算して表示します。お試し版を使っていても通常版の単価で計算する参考値です。アプリを起動してからの分と、月ごと (日本時間で区切ります) の累計を UserDefaults に保存します。入力を直して途中で止めた翻訳は使用量が返らないので、それまでの実測の「1 文字あたりのトークン数」から見積もります。単価は `PlamoPricing` (`Sources/Translation/PlamoUsage.swift`) にあります。
- お試し版のモデルでは、無料プランでも、送った文章と訳文が学習に使われません。無料プランで通常版を使うと、学習に使われることがあります (設定画面にも注意書きを出しています)。

## ファイルの翻訳 (Mac)

PDF・Word (.docx)・PowerPoint (.pptx) を訳して、同じフォルダに「名前_ja.拡張子」(翻訳先が英語なら `_en`) として保存します。⌘O、ヘッダーの「ファイルを翻訳」、ウインドウへのドロップのどれかで始めます。翻訳方法は、メイン画面で選んでいるもの (端末内のモデル / PLaMo API) を使います。

- **Word・PowerPoint** (`Sources/Mac/Files/OfficeFile.swift`): ZIP を展開し、XML の段落 (`w:p` / `a:p`) の文字だけを訳文に置き換えます。表・図・段落の書式はそのままです。太字やリンクなど書式の違う部分は `<iN>` の印でモデルに渡し、訳文でも同じ書式のランに戻します。タブ・改行・図の前後は別々に訳します。対象は、本文・ヘッダー・フッター・脚注 (Word) と、スライドとノート (PowerPoint) です。
- **PDF**: [PdfCraft](https://github.com/storytold/pdfcraft) の `pdfcraft-cli` があればそれを使い、なければ PDFKit で描きます。
  - **PdfCraft がある場合** (`Sources/Mac/Files/PdfCraftPDFFile.swift`, `PdfCraft.swift`): `pdfcraft-cli mcp` を起動し、`text_paragraphs` で段落を読み、`text_edit` で段落の文字を描く命令そのものを訳文に書き換えます。背景・文字の色・位置は残り、元の文章はファイルから消えます。日本語の字形は、PdfCraft の配布版に入っているフォントから補います。描けない文字 (絵文字など) で断られたら、その文字を除いてやり直し、それでも断られた段落だけを下の方法で描きます。`run --script` は 1 か所失敗するとその後を全部止めるので、1 つずつ結果を受け取れる MCP で呼んでいます。
  - **PdfCraft がない場合** (`Sources/Mac/Files/PDFFile.swift`): 近い行を段落にまとめ、元のページの上でその場所を白く塗って訳文を描きます。収まらないときは文字を小さくします。元の文字はページの中に残ります (見えませんが、検索やコピーには出ます)。
  - `pdfcraft-cli` は、設定の「一般 → PDF の翻訳」の「入れる」で、GitHub の最新版の `pdfcraft-cli-<版>-macos-universal.zip` を `~/Library/Application Support/Yaku/PdfCraft/` に入れます (`PdfCraftInstaller.swift`)。配布元の SHA256SUMS.txt と照らし合わせ、開発元 (Team ID DJ6XS33FX8) の Developer ID 署名を確かめてから入れます。PdfCraft.app (DMG) にはコマンドが入っていないので使えません。探す順番は、環境変数 `YAKU_PDFCRAFT_CLI`、設定で選んだ場所、Yaku が入れた場所、`/opt/homebrew/bin` などです。アプリには同梱していません (展開すると 200 MB ほどあります)。
  - 画像だけの PDF やパスワード付きの PDF は訳せません。

## 長い文章

文字数の上限はありません。端末内のモデルでも区画に分けて上から順に訳し、スクロールした先の区画を優先します。まだ訳していない区画は、原文を薄く表示します。

原文と訳文を左右に並べているときは、片方をスクロールすると、もう片方が同じ段落まで動きます (`Sources/Views/ScrollSync.swift`)。位置は「原文の何行目の、行内のどのあたりか」で表し、行ごとに合わせるので、訳文の長さが原文と違ってもずれが積み重なりません。合わせる基準の線は、いちばん上では画面の上端、いちばん下では画面の下端にあり、その間はスクロールの進み具合に比例して動きます (左右で速さを変えて動きます)。そのため、長さが違っても両方とも最後まで表示できます。訳文の行数が原文とそろわない区画 (生成途中など) は、区画全体で合わせます。訳文は見えている付近の区画だけを描き、行の位置は区画ごとに持って二分探索で引きます (50 万文字でも重くなりません)。まだ描いていない区画の高さは文字数から見積もるので、非常に長い文章で端まで一気に飛ぶと、少し手前で止まることがあります (もう一度スクロールすると端まで行きます)。この同期は macOS 15 / iOS 18 以降だけで動きます (それより前の OS では同期しません)。上下に並べているときも同期しません。

## アイコン

`Resources/AppIcon.icon` は Icon Composer 形式 (Liquid Glass 対応) です。アプリ名にちなんだ横向きのヤクを、図鑑の挿絵のような線画 (グレースケール) で描いています。
毛並みは固定シードの乱数で引いた線なので、毎回同じ絵になります。SVG は `swift scripts/make-app-icon.swift Resources/AppIcon.icon/Assets` で生成します。
色やガラス効果は、Icon Composer で `AppIcon.icon` を開いて調整できます。

## 配布用の DMG (Mac)

`scripts/make-dmg.sh` を実行すると、Developer ID で署名して Apple の公証を受けた DMG を `.build/release/Yaku-<版>.dmg` に作ります (SHA-256 も `.sha256` に書きます)。版は `project.yml` の `MARKETING_VERSION` で決まります。できた DMG は GitHub の Releases に置きます。モデルは DMG に入れず、アプリが初回起動時にダウンロードします。

前もって一度だけ、次の 2 つを用意してください。

1. **Developer ID Application 証明書**: Xcode → Settings → Accounts → チーム → Manage Certificates → + → Developer ID Application で作ります (Apple Developer Program のアカウント所有者だけが作れます)。
2. **公証用の認証情報**: [appleid.apple.com](https://appleid.apple.com) でアプリ用パスワードを作り、ターミナルで次を実行してキーチェーンに保存します (パスワードは聞かれたときに入力します)。

   ```sh
   xcrun notarytool store-credentials yaku-notary --apple-id <Apple ID> --team-id 3DMS3A7V3B
   ```

`SKIP_NOTARIZE=1 scripts/make-dmg.sh` を実行すると、署名と公証をせずに DMG を作ります (中身を確かめるためのもので、配布には使いません)。iPhone 版は DMG では配れません (App Store / TestFlight を使います)。

## テスト

```sh
xcodebuild -project Yaku.xcodeproj -scheme Yaku -destination 'platform=macOS' test
```

- `RealModelTests` は、Mac のアプリコンテナにモデルがダウンロード済みのときだけ、実際のモデルで翻訳します。
- `PdfCraftTests` は、`pdfcraft-cli` が見つかるときだけ動きます。入れていない場合は、`TEST_RUNNER_YAKU_PDFCRAFT_CLI=/path/to/pdfcraft-cli xcodebuild … test` のように場所を渡してください。
- `PlamoAPILiveTests` は、リポジトリ直下の `.env` に `PLAMO_API_KEY=…` があるときだけ、実際の API (お試し版のモデル) で翻訳します。`.env` はコミットしないでください。

## ライセンス

- コード: MIT License (`LICENSE`) です。[jammaru/sakutto](https://github.com/jammaru/sakutto) (MIT) から移植したコードを含みます。`Resources/Licenses/` を参照してください。
- PLaMo のモデル (GGUF) はこのリポジトリに含まれていません。アプリが Hugging Face の公式リビジョンからダウンロードします。モデルの利用には PLaMo Community License が適用されます。
- PdfCraft: 同梱していません。設定から、配布元の `pdfcraft-cli` (MIT または Apache-2.0) をダウンロードして使います。
- PLaMo 3 Translate: PLaMo Community License (Preferred Networks, Inc.)。Built with PLaMo.
- llama.cpp: MIT です。

# Yacool

オフラインまたはオンラインで原文と訳文を左右に並べて翻訳 & ファイル翻訳ができる Mac / iPhone 用アプリです。

![Yacool のデモ: 端末内での翻訳、原文と訳文の同期スクロール、ほかのアプリからのクイック翻訳、画面の範囲を囲んでの画像の翻訳、PDF のファイル翻訳](docs/demo.webp)

- **オフラインで翻訳できる**: 最初にモデルをダウンロードすれば、テキストもファイルもネットにつながずに訳せます。文章が端末の外に出ません。
- **必要なときだけ高品質な API を使える**: 自分の PLaMo API キーを設定すると、より高品質な API で訳せます。月額の契約はなく、使った分だけの従量課金です。料金の目安はアプリに表示し、画面に表示した部分だけを送るので、無駄な料金がかかりません。
- **どのアプリからでも翻訳できる (Mac)**: ショートカットキー (⌃Y) を押すと、前面のアプリで読んでいる文章や選んだ文字列をその場で訳します。
- **画像の中の文字も翻訳できる (Mac)**: ⌃⇧Y を押して画面をドラッグで囲むと、画像や動画の字幕など、選択できない文字を読み取って訳します。読み取りも端末の中で行います。
- **ほかのアプリやショートカットから呼び出せる**: iPhone では、文章を選んだときのメニューの「翻訳」や、共有メニューの「Yacool で翻訳」で、選んだ文章をその場で訳せます (PLaMo API を使います)。ショートカット・Siri・アクションボタン・コントロールセンターから、クリップボードの文章を Yacool で訳すこともできます。
- **ファイルを見た目のまま翻訳できる (Mac)**: PDF・Word・PowerPoint を、表・図・書式を保ったまま訳して保存します (PDF は、無料の [PdfCraft](https://github.com/storytold/pdfcraft) をアプリの設定から入れると、背景を残したまま文字だけを書き換えます)。
- **書式や長さを気にしなくてよい**: 太字・リンク・箇条書きなどの書式を保ったまま訳します。文字数の上限もありません。
- **無料でアカウントも要らない**: 広告も登録もなく、ソースコードは MIT ライセンスで公開しています。

## ダウンロード (Mac)

**[最新版をダウンロード](https://github.com/kempei/yacool/releases/latest)** (macOS 14 以降、Apple Silicon / Intel)

- Releases のページから `Yacool-<版>.dmg` をダウンロードして開き、Yacool を「アプリケーション」にドラッグしてください。
- 初回起動時に翻訳モデル (PLaMo 3 Translate) を Hugging Face からダウンロードします。
- 0.4.0 より後の版は、新しい版が出ると知らせ、ボタンを押すだけで入れ替わります ([Sparkle](https://sparkle-project.org))。「Yacool → アップデートを確認…」でいつでも確かめられ、自動の確認は設定の「一般 → アップデート」で切れます。0.4.0 以前の版には、新しい DMG を入れ直してください。
- iPhone 版はまだ配布していません。下の手順でビルドしてください。

## ビルド

```sh
brew install xcodegen cmake
scripts/build-llama-xcframework.sh   # llama.cpp b13171 から Vendor/llama.xcframework を作る (iOS シミュレータ対応)
xcodegen generate
open Yacool.xcodeproj
```

- iPhone 実機のビルド時には Signing & Capabilities で自分のチームを選んでください。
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
| `Sources/Translation/PlamoAPI.swift` | PLaMo API のクライアント (共有メニューの拡張と共有します) |
| `Sources/Translation/APITranslator.swift` | API で訳す `APITranslator` (区画・書式の印の扱い、キャッシュ) |
| `Sources/Translation/Translator.swift` | 生成 → 品質判定 → 予算を増やして再試行 → 強い整形で再試行 → だめなら原文のまま |
| `Sources/Rich/InlineMarkup.swift` | 書式付きの原文を `<i1>…</i1>` の印付きの行に変換し、訳文の印から書式を戻します |
| `Sources/Rich/RichText.swift` | HTML / Web アーカイブ / RTF の読み込みと書式の正規化、書式付きでのコピー |
| `Sources/Imaging/` | 画像の文字の読み取り (Vision) と、読み取った行を文章に組み直す処理 |
| `Sources/Mac/` | クイック翻訳 (ショートカットキー・画面の文章の読み取り・浮かぶ訳文ウインドウ・画面の範囲の取り込み) |
| `Sources/Views/SourceTextView.swift` | 原文の入力欄。「書式を保持」のオン・オフでペーストの扱いを切り替えます |
| `Sources/Views/TranslatorView.swift` | 翻訳画面。iOS 26 / macOS 26 では Liquid Glass で表示します |
| `Sources/Intents/YacoolIntents.swift` | ショートカット・Siri 用の操作 (App Intents) |
| `Extensions/Controls/` | コントロールセンターの「クリップボードを翻訳」(iOS 18 以降) |
| `Extensions/Share/` | 共有メニューの「Yacool で翻訳」(iPhone。PLaMo API で訳します) |
| `Extensions/Translate/` | 文章を選んだときのメニューの「翻訳」(iPhone、iOS 18.4 以降。PLaMo API で訳します) |
| `Extensions/Common/` | 上の 2 つの拡張が共有する、シートの中の翻訳の画面 |

## 書式付きのペースト

入力欄の下の「書式を保持」をオンにすると、HTML やリッチテキストを太字・斜体・リンク・見出し・箇条書きなどの書式付きで貼り付け、訳文も同じ書式で表示します。
書式の箇所は `<iN>` の印にしてモデルに渡し、訳文の印が崩れていたら、そのピースだけ印なしで訳し直します。オフのときはテキストだけを貼り付けます。

## クイック翻訳 (Mac のみ)

⌃Y (設定で変更できます) を押すと、前面のアプリに表示されている文章を読み取り、文章のすぐそばに浮かぶパネルに訳文を表示します。ふだんは訳文だけを見せ、パネルの上の端にマウスを寄せるとアプリ名や言語が、下の端に寄せるとコピーなどの操作が現れます。広がった端の隅をつかむと大きさを変えられ、文字以外の場所をつかむと動かせます。パネルの外をクリックするか Esc を押すと閉じます。

- 間違えて閉じたら、元のアプリを前面にしてもう一度 ⌃Y を押すと、同じ訳文が出ます。PLaMo API で訳していたときも、覚えておいた訳文を使うので料金はかかりません。クリックで選択が外れても、同じウインドウで 10 秒以内に押し直せば、さっき選んでいた文章を訳します。
- 読む順番: 選択している文字列 (アドレスバーなど 1 行の入力欄の選択は除きます) → Web の表示部分 (ブラウザのページ、メールの本文など。いちばん長いもの) → ウインドウ内のテキスト欄や文字。
- 読み取りにはアクセシビリティ API (`Sources/Mac/ScreenTextReader.swift`) を使います。Chromium 系のブラウザには、`AXEnhancedUserInterface` でツリーを作るよう頼みます。
- ショートカットは Carbon の `RegisterEventHotKey` (`Sources/Mac/HotKey.swift`) で登録するので、許可は要りません。文章を読むにはアクセシビリティの許可が必要です。
- 他のアプリの画面を読むため、Mac 版は App Sandbox を使っていません。データは `~/Library/Application Support/com.iga-network.yaku/` に置き、以前のサンドボックス版のモデルと設定は初回起動時に移します。
- ビルドし直してもアクセシビリティの許可が外れないよう、Mac 版も開発用証明書 (チーム 3DMS3A7V3B) で署名しています。
- メイン画面とクイック翻訳が同時に翻訳しても壊れないよう、`LlamaEngine` は生成を 1 つずつ順番に行います。

### 画面の範囲を囲んで翻訳

⌃⇧Y (設定で変更できます) を押すと、その瞬間の画面を止めて暗くします。訳したいところをドラッグで囲むと、中の文字を読み取り、同じパネルに訳文を表示します。Esc か右クリックでやめます。

- 画面は ScreenCaptureKit で撮るので、画面収録の許可が必要です (`Sources/Mac/ScreenCapture.swift`)。macOS の確認は、設定での許可と、初めて撮るときの 2 回あります。あとから不意に出ないよう、許可されたらすぐ (開き直したときは起動後すぐ) 試しに 1 枚撮り、続けて答えられるようにしています。
- 文字は OS の Vision で読み取り、行末で切れた文をつなぎ、段組みを順に並べます (`Sources/Imaging/`)。縦書きは macOS 26 以降で読めます。
- Vision のモデルの準備に、アプリを入れたあとの最初の 1 回だけ数十秒かかります。待たせないよう、起動時に裏で済ませます。

## 画面

- 原文と訳文を、幅の広い画面では左右に、iPhone の縦向きのような狭い画面では上下に並べます。
- 上下に並べているとき、訳文をスクロールし始めると、原文と言語の選択をたたんで訳文を広げます。上の「原文」バーを押すと元に戻ります。原文をスクロールし始めると、原文側を 7 割ほどに広げます。
- iOS 26 / macOS 26 では Liquid Glass で表示します。ボタンの列はガラスのカプセルにして文章の上に浮かせ、iPhone では言語の行が「原文」バーへ形を変えます。翻訳方法のバッジは、PLaMo API のときは色付きのガラスになります。それより前の OS では、これまでの見た目のままです。
- 設定 → 一般 の「ガラス」で、縁に虹色が差す「色ガラス」と、iPhone のホーム画面でフォルダを開いたときのような、色の付かない平たい「透明」を選べます (`Sources/Views/GlassStyle.swift`)。クイック翻訳のパネルと翻訳画面の両方に使います。iPhone の翻訳画面では地もアイコンの色をぼかした壁紙のような色になり、Mac の翻訳画面では地はそのままで、訳文の台だけが変わります。
- Mac では、翻訳方法・「ファイルを翻訳」・設定をウインドウのツールバーに置きます。

## ショートカット・コントロールセンター・共有メニュー

- **ショートカット・Siri・アクションボタン** (`Sources/Intents/YacoolIntents.swift`): 「クリップボードを翻訳」と「テキストを翻訳」の 2 つの操作があります。どちらも Yacool を開いて、翻訳画面に文章を入れて訳します。ショートカット App に最初から並び、Siri には「Yacool で翻訳」「Yacool でクリップボードを翻訳」のように頼めます。
- **コントロールセンター** (iOS 18 以降、`Extensions/Controls/`): 「クリップボードを翻訳」のコントロールを、コントロールセンター・ロック画面・アクションボタンに置けます。押すと `yaku://translate-clipboard` で Yacool を開きます。
- **URL**: `yaku://translate?text=…` で開くと、その文章を訳します。`yaku://translate-clipboard` はクリップボードの文章を訳します。
- **共有メニュー** (iPhone、`Extensions/Share/`): ほかのアプリで文章を選んで「共有」→「Yacool」を選ぶと、シートの中で訳文を表示し、コピーできます。
  - 共有メニューから呼ばれる拡張はメモリの上限が小さく、端末内のモデルを動かせないため、PLaMo API で訳します。Yacool の設定で API キーを入れておいてください。
  - 日本語の文章は英語に、それ以外は日本語に訳します。モデルはお試し版 (期間が過ぎたら通常版) を使います。
  - ここで使った分は、アプリの料金の目安には入りません。
- **選択メニューの「翻訳」** (iPhone、iOS 18.4 以降、`Extensions/Translate/`): 設定 → アプリ → デフォルトのApp → 翻訳 で Yacool を選ぶと、どのアプリでも文章を選んで「翻訳」を押したときに、Yacool のシートで訳します。
  - 共有メニューと同じく PLaMo API で訳し、同じシートの画面 (`Extensions/Common/`) を使います。編集できる欄の文章なら「置き換える」で訳文に置き換えられます。
  - アプリに `com.apple.developer.translation-app` の権限を付けています (開発用の署名でも使えます)。
  - 拡張が通信するための `com.apple.developer.translation-ui-provider.network-access` は、拡張ではなくアプリの Info.plist に置きます。

## モデルの切り替え

- 初回起動時に `plamo-3-translate-0.8b-Q4_K_M.gguf` をダウンロードし、Application Support/Models に保存します (iCloud バックアップの対象外)。
- Mac では、設定 → モデルで 2B 版のダウンロードや切り替えができます。iPhone / iPad では、メモリが足りず古い端末で落ちるおそれがあるため 2B 版は使わず、以前のバージョンでダウンロードした 2B 版のファイルは起動時に消します。
- 新しいモデルを使うには、`ModelCatalog.builtIn` に追記するか、設定画面の「URL からモデルを追加」で GGUF の URL を指定します。
  プロンプト形式が違うモデルは、`PromptFormat` にケースを足して `PromptBuilder` を実装してください。

## PLaMo API

- 設定 → 翻訳方法で、用途ごと (テキスト翻訳・クイック翻訳) に既定の翻訳方法を選べます。メイン画面ではヘッダーのバッジで、クイック翻訳ではパネルの下の端にマウスを寄せると出るメニューで、その場で切り替えられます。
- API キーは、設定 → 翻訳方法 → PLaMo API で、端末のキーチェーンに保存されます。iPhone では共有メニューの拡張からも読めるよう、アプリと拡張で共有するキーチェーンのグループ (`com.iga-network.yaku.shared`) に置きます。以前のバージョンで保存したキーは、起動時にこのグループへ移します。
- `POST https://api.platform.preferredai.jp/v1/chat/completions` に `plamo-3.0-translate` 系のモデルを指定し、原文を user メッセージ、言語・文体・用語集を `chat_template_kwargs` で渡して、ストリーミングで受け取ります。
- 文字数の上限はありません。見ないまま終わった部分には料金がかかりません。全部訳したいときは「すべて翻訳」を押してください。
- 1 区画は、改行・字下げ・`<iN>` の書式の印を保ったまま 1 回で送ります (API はこれらを保って訳します)。書式付きの原文で行の数や印がずれたときだけ、1 行ずつ訳し直します。
- 訳文の使い回し (`Sources/Translation/TranslationCache.swift`): 一度訳した文章は、最後に使ってから 1 時間、メモリの中に覚えておきます。もう一度訳すときは送らないので、料金は重なりません。メイン画面・クイック翻訳・ファイルの翻訳で共通です。
  - 行ごとに覚えるので、ページの一部だけが変わったときや、一部を書き直したときは、変わった行だけを送ります。文が前後の行にまたがっていそうな行は、つながる行も同じときだけ使い回します。変わった行は周りの文章なしで訳すので、全体を一度に訳したときと言葉づかいが少し変わることがあります。
  - 訳している途中でクイック翻訳を閉じても、もう送った区画 (最大 2,000 文字ほど) は裏で最後まで受け取ります。次に開いたときにすぐ出せます。
  - ディスクには書きません。アプリを終了すると消えます。
- 失敗したとき (利用の上限・通信エラーなど) は続けて送らずに止め、「再試行」で再開します。
- 既定のモデルはお試し版の `plamo-3.0-translate-trial` (2027-01-31 まで無料) です。期間が過ぎたら、自動で `plamo-3.0-translate` を使います。
- 料金の目安: API の応答の最後に入る使用量 (入力・出力のトークン数) を記録し、通常版 `plamo-3.0-translate` の Standard プランの単価で計算して表示します。お試し版を使っていても通常版の単価で計算する参考値です。アプリを起動してからの分と、月ごと (日本時間で区切ります) の累計を UserDefaults に保存します。入力を直して途中で止めた翻訳は使用量が返らないので、それまでの実測の「1 文字あたりのトークン数」から見積もります。単価は `PlamoPricing` (`Sources/Translation/PlamoUsage.swift`) にあります。

## ファイルの翻訳 (Mac)

PDF・Word (.docx)・PowerPoint (.pptx) を訳して、同じフォルダに「名前_ja.拡張子」(翻訳先が英語なら `_en`) として保存します。⌘O、ヘッダーの「ファイルを翻訳」、ウインドウへのドロップのどれかで始めます。翻訳方法は、メイン画面で選んでいるもの (端末内のモデル / PLaMo API) を使います。

- **Word・PowerPoint** (`Sources/Mac/Files/OfficeFile.swift`): ZIP を展開し、XML の段落 (`w:p` / `a:p`) の文字だけを訳文に置き換えます。表・図・段落の書式はそのままです。太字やリンクなど書式の違う部分は `<iN>` の印でモデルに渡し、訳文でも同じ書式のランに戻します。タブ・改行・図の前後は別々に訳します。対象は、本文・ヘッダー・フッター・脚注 (Word) と、スライドとノート (PowerPoint) です。
- **PDF**: [PdfCraft](https://github.com/storytold/pdfcraft) の `pdfcraft-cli` があればそれを使い、なければ PDFKit で描きます。
  - **PdfCraft がある場合** (`Sources/Mac/Files/PdfCraftPDFFile.swift`, `PdfCraft.swift`): `pdfcraft-cli mcp` を起動し、`text_paragraphs` で段落を読み、`text_edit` で段落の文字を描く命令そのものを訳文に書き換えます。背景・文字の色・位置は残り、元の文章はファイルから消えます。日本語の字形は、PdfCraft の配布版に入っているフォントから補います。描けない文字 (絵文字など) で断られたら、その文字を除いてやり直し、それでも断られた段落だけを下の方法で描きます。`run --script` は 1 か所失敗するとその後を全部止めるので、1 つずつ結果を受け取れる MCP で呼んでいます。
  - **PdfCraft がない場合** (`Sources/Mac/Files/PDFFile.swift`): 近い行を段落にまとめ、元のページの上でその場所を白く塗って訳文を描きます。収まらないときは文字を小さくします。元の文字はページの中に残ります (見えませんが、検索やコピーには出ます)。
  - `pdfcraft-cli` は、設定の「一般 → PDF の翻訳」の「入れる」で、GitHub の最新版の `pdfcraft-cli-<版>-macos-universal.zip` を `~/Library/Application Support/Yaku/PdfCraft/` に入れます (`PdfCraftInstaller.swift`)。配布元の SHA256SUMS.txt と照らし合わせ、開発元 (Team ID DJ6XS33FX8) の Developer ID 署名を確かめてから入れます。PdfCraft.app (DMG) にはコマンドが入っていないので使えません。探す順番は、環境変数 `YAKU_PDFCRAFT_CLI`、設定で選んだ場所、Yacool が入れた場所、`/opt/homebrew/bin` などです。アプリには同梱していません (展開すると 200 MB ほどあります)。
  - 画像だけの PDF やパスワード付きの PDF は訳せません。

## 長い文章

文字数の上限はありません。端末内のモデルでも区画に分けて上から順に訳し、スクロールした先の区画を優先します。まだ訳していない区画は、原文を薄く表示します。

原文と訳文を左右に並べているときは、片方をスクロールすると、もう片方が同じ段落まで動きます (`Sources/Views/ScrollSync.swift`)。位置は「原文の何行目の、行内のどのあたりか」で表し、行ごとに合わせるので、訳文の長さが原文と違ってもずれが積み重なりません。合わせる基準の線は、いちばん上では画面の上端、いちばん下では画面の下端にあり、その間はスクロールの進み具合に比例して動きます (左右で速さを変えて動きます)。そのため、長さが違っても両方とも最後まで表示できます。訳文の行数が原文とそろわない区画 (生成途中など) は、区画全体で合わせます。訳文は見えている付近の区画だけを描き、行の位置は区画ごとに持って二分探索で引きます (50 万文字でも重くなりません)。まだ描いていない区画の高さは文字数から見積もるので、非常に長い文章で端まで一気に飛ぶと、少し手前で止まることがあります (もう一度スクロールすると端まで行きます)。この同期は macOS 15 / iOS 18 以降だけで動きます (それより前の OS では同期しません)。上下に並べているときも同期しません。

## テスト

```sh
xcodebuild -project Yacool.xcodeproj -scheme Yacool -destination 'platform=macOS' test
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

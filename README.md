# Yaku

DeepL のような 2 ペイン UI で、端末内だけで翻訳する Mac / iPhone 用アプリ。
翻訳モデルは PLaMo 3 Translate (GGUF) を llama.cpp で動かす。翻訳の仕組みと品質担保は
[jammaru/sakutto](https://github.com/jammaru/sakutto) (MIT) を参考に Swift へ移植した。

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

## アイコン

`Resources/AppIcon.icon` は Icon Composer 形式 (Liquid Glass 対応)。アプリ名にちなんだ横向きのヤクを、図鑑の挿絵のような線画 (グレースケール) で描いたもの。
毛並みは固定シードの乱数で引いた線なので毎回同じ絵になる。SVG は `swift scripts/make-app-icon.swift Resources/AppIcon.icon/Assets` で生成する。
色やガラス効果は Icon Composer で `AppIcon.icon` を開いて調整できる。

## テスト

```sh
xcodebuild -project Yaku.xcodeproj -scheme Yaku -destination 'platform=macOS' test
```

`RealModelTests` は Mac のアプリコンテナにモデルがダウンロード済みのときだけ実モデルで翻訳する。

## ライセンス

- コード: sakutto (MIT) の移植部分を含む。`Resources/Licenses/` を参照。
- PLaMo 3 Translate: PLaMo Community License (Preferred Networks, Inc.)。Built with PLaMo.
- llama.cpp: MIT。

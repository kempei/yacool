# App Store 掲載情報の下書き (iPhone / iPad)

App Store Connect に入力する内容の下書きです。文字数の上限は App Store Connect の表示で確かめてください。

## 基本

| 項目 | 内容 |
| --- | --- |
| 名前 (30 文字まで) | Yacool - オフライン翻訳 |
| サブタイトル (30 文字まで) | 端末の中で訳せる翻訳アプリ |
| 主なカテゴリ | 仕事効率化 (Productivity)。副: 参考資料 (Reference) |
| 価格 | 無料 (App 内課金なし) |
| 主な言語 | 日本語 |
| バンドル ID | com.iga-network.yaku |
| SKU | yacool-ios |
| サポート URL | https://github.com/kempei/yacool/issues |
| マーケティング URL | https://github.com/kempei/yacool |
| プライバシーポリシー URL | https://github.com/kempei/yacool/blob/main/docs/privacy-policy.md |
| 著作権 | 2026 kempei |

「Yacool」だけの名前が空いていれば、それでもかまいません。

## プロモーションテキスト (170 文字まで)

オフラインで翻訳できる無料のアプリです。文章は端末の外に出ません。必要なときだけ、自分の PLaMo API キーでより高品質に訳せます。Built with PLaMo.

## 説明

```
Yacool は、原文と訳文を並べて翻訳するアプリです。翻訳モデル PLaMo 3 Translate を端末の中で動かすので、ネットにつながっていなくても訳せ、文章は端末の外に出ません。

■ オフラインで翻訳
最初に翻訳モデル (約 573 MB) をダウンロードすれば、あとは機内モードでも訳せます。

■ 必要なときだけ高品質な API
自分の PLaMo API キーを設定すると、より高品質な PLaMo API で訳せます。月額の契約はなく、使った分だけ Preferred Networks に支払います。料金の目安はアプリに表示します。API に文章を送る前には、必ず確認します。

■ ほかのアプリから
共有メニューの「Yacool で翻訳」で、選んだ文章をその場で訳せます (PLaMo API を使います)。ショートカット・Siri・アクションボタン・コントロールセンターから、クリップボードの文章を訳すこともできます。

■ 長い文章も、書式もそのまま
文字数の上限はありません。太字・リンク・箇条書きなどの書式を保ったまま訳します。

■ 読みやすい画面
訳文をスクロールすると原文をたたんで訳文を広げます。iOS 26 では Liquid Glass で表示します。

■ 無料・登録不要
広告もアカウントもありません。ソースコードは GitHub で公開しています (MIT License)。

対応言語: 日本語・英語・中国語・韓国語・ドイツ語・フランス語・スペイン語ほか

Built with PLaMo. PLaMo 3 Translate は Preferred Networks, Inc. の PLaMo Community License で提供されています。翻訳モデルはアプリに含まれず、初回起動時に Hugging Face からダウンロードします。
```

## キーワード (100 文字まで、カンマ区切り)

```
翻訳,オフライン,英語,日本語,英訳,和訳,PLaMo,AI翻訳,プライバシー,翻訳機,中国語,韓国語
```

## この版の新機能 (初回は不要)

なし (初回リリース)

## 年齢制限の質問

すべて「なし」で、4+ になる想定です。

- 利用者が作るコンテンツ・ウェブへの自由なアクセス: なし (翻訳する文章は利用者が入れたもので、ほかの利用者には見えません)
- 医療・ギャンブル・暴力などの内容: なし

## App のプライバシー (データの収集)

「データを収集しない」と答える想定です。

- 開発者はデータを受け取りません。
- PLaMo API に送る文章は、利用者が自分のキーで、同意したうえで Preferred Networks に送るもので、開発者やその提携先が受け取るものではありません。Apple の定義では、リアルタイムの処理のためだけに送り、保存しないものは「収集」に当たらない場合があります。気になる場合は「その他のユーザコンテンツ」を「App の機能」の目的で、「ユーザに関連付けられない」として申告してください。

## 輸出コンプライアンス

`ITSAppUsesNonExemptEncryption = NO` を Info.plist に入れてあります (HTTPS だけを使います)。

## 審査用のメモ (App Review Information → Notes)

```
Yacool translates text on the device with the PLaMo 3 Translate model (llama.cpp).

- On first launch the app downloads the translation model (about 573 MB) from Hugging Face. Please allow a few minutes on Wi-Fi. This is model data (weights), not executable code.
- After the download everything works offline. No account or sign-in is needed.
- PLaMo API is optional. It needs the user's own API key from Preferred Networks (https://plamo.preferredai.jp/api), which users pay for directly; there are no in-app purchases. Before any text is sent to the API, the app shows a consent screen naming Preferred Networks as the recipient.
- The share extension ("Yacool で翻訳") uses PLaMo API, so it shows a message asking for an API key when none is set. The main app works fully without a key.
- Shortcuts: "クリップボードを翻訳" and "テキストを翻訳" open the app and translate. The Control Center control "クリップボードを翻訳" (iOS 18+) does the same.
```

デモ用の API キーは渡さない想定です (料金がかかるため)。審査で求められたら、そのときに考えます。

## スクリーンショット

`docs/app-store/screenshots/` に置きます。

- iPhone 6.9 インチ (1320 × 2868): 必須
- iPad 13 インチ (2064 × 2752): iPad に対応するので必須

いまあるもの: `iphone-1-en-ja.png` / `iphone-2-ja-en.png` (1320 × 2868)、`ipad-1-en-ja.png` / `ipad-2-ja-en.png` (2064 × 2752)。Debug ビルドに `-YacoolDemoTextFile <パス>` を渡して起動すると、そのファイルの文章を訳した画面になる (撮り直し用。Release には入らない)。

## 公開までに残っている手順 (開発者が行う)

1. 変更をコミットして push する (プライバシーポリシーの URL が GitHub で見られるようになる)。
2. [App Store Connect](https://appstoreconnect.apple.com) → アプリ → + → 新規アプリ。プラットフォーム iOS、名前・主な言語・バンドル ID `com.iga-network.yaku`・SKU を入れる。名前が使われていたら別の案にする。
3. Xcode で `Yacool.xcodeproj` を開き、スキーム Yacool・送り先 Any iOS Device で Product → Archive。Organizer の Distribute App → App Store Connect → Upload。初回は配布用の証明書とプロファイルを Xcode が作る (Apple ID でのサインインが要る)。`CURRENT_PROJECT_VERSION` はアップロードのたびに上げる。
4. TestFlight で実機の動作を確かめる (モデルのダウンロード、共有メニュー、同意画面、ショートカット、コントロール)。
5. App Store Connect に、この下書きの説明・キーワード・URL・スクリーンショット・年齢制限・App のプライバシー・審査用メモを入れ、ビルドを選んで審査に出す。

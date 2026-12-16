# Yacool: 開発メモ

## 配布用の DMG を作って公開する (Mac)

`scripts/make-dmg.sh` で、Developer ID で署名して Apple の公証を受けた DMG を `.build/release/Yacool-<版>.dmg` に作る (SHA-256 は `.sha256` に書く)。版は `project.yml` の `MARKETING_VERSION`。モデルは DMG に入れない (アプリが初回起動時にダウンロードする)。

手順:

1. `project.yml` の `MARKETING_VERSION` を上げる。
2. `scripts/make-dmg.sh` を実行する。公証の結果が出るまで数分から 20 分ほどかかるので、バックグラウンドで実行する。
3. リリースの説明 (Markdown) を書き、`scripts/make-appcast.sh <説明のファイル>` で自動更新用の `.build/release/appcast.xml` を作る。できたファイルは書き換えない (署名が合わなくなる)。
4. `gh release create v<版> .build/release/Yacool-<版>.dmg .build/release/Yacool-<版>.dmg.sha256 .build/release/appcast.xml` で GitHub の Releases に置く。説明には主な変更、インストール方法、ライセンス (PLaMo Community License、「Built with PLaMo」、モデルは DMG に含まれないこと) を書く。リリースの公開は外に出る操作なので、必ずユーザーに確かめてから行う。`appcast.xml` を付け忘れると、アプリが更新を確かめられなくなる (`releases/latest/download/appcast.xml` を読むため)。

前提 (ユーザーが一度だけ用意済み。Claude は Apple ID やアプリ用パスワードを扱わない):

- **Developer ID Application 証明書**: Xcode → Settings → Accounts → チーム → Manage Certificates → + → Developer ID Application (Apple Developer Program のアカウント所有者だけが作れる)。
- **公証用の認証情報**: [appleid.apple.com](https://appleid.apple.com) でアプリ用パスワードを作り、ユーザー自身がターミナルで次を実行してキーチェーンに保存する (プロファイル名 `yaku-notary`)。

  ```sh
  xcrun notarytool store-credentials yaku-notary --apple-id <Apple ID> --team-id 3DMS3A7V3B
  ```

- **更新用の秘密鍵**: 自動更新 (Sparkle) の署名に使う。この Mac のログインキーチェーンにある (サービス `https://sparkle-project.org`、アカウント `yacool`)。公開鍵は `project.yml` の `SUPublicEDKey`。中身を表示したり、リポジトリに入れたりしない。

`SKIP_NOTARIZE=1 scripts/make-dmg.sh` は署名と公証をせずに DMG を作る (中身を確かめるため。配布には使わない)。iPhone 版は DMG では配れない (App Store / TestFlight)。

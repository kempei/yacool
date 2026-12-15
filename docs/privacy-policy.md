# Yacool プライバシーポリシー

最終更新日: 2026 年 12 月 13 日

Yacool (以下「本アプリ」) は、原文と訳文を並べて翻訳する Mac / iPhone 用のアプリです。本アプリでの情報の扱いを説明します。

## 開発者は情報を集めません

本アプリの開発者は、利用者の情報を一切集めません。翻訳した文章・設定・利用状況を開発者のサーバーに送る仕組みはなく、広告・アクセス解析・トラッキングも使っていません。

## 端末内のモデルで翻訳するとき

翻訳は端末の中で行い、文章を端末の外に送りません。

## PLaMo API で翻訳するとき

利用者が自分の PLaMo API キーを設定し、送信に同意したときだけ、翻訳する文章を Preferred Networks, Inc. の PLaMo API (`api.platform.preferredai.jp`) に送ります。

- 送った文章の扱いは、Preferred Networks, Inc. の [PLaMo API の利用規約とプライバシーポリシー](https://plamo.preferredai.jp/api) に従います。
- 開発者は、送った文章を受け取りも保存もしません。
- iPhone の共有メニューの「Yacool で翻訳」は、常に PLaMo API で翻訳します (送信の前に同意を確かめます)。

## 端末に保存するもの

次の情報は端末の中だけに保存し、外部には送りません。

- 翻訳の設定 (言語・文体・用語集など)
- PLaMo API の料金の目安 (使ったトークン数の累計)
- PLaMo API キー (端末のキーチェーン)
- ダウンロードした翻訳モデル

入力した文章と訳文は保存しません (アプリを終了すると消えます)。

## 外部との通信

本アプリが通信するのは次の場合だけです。

| 通信先 | 目的 |
| --- | --- |
| `huggingface.co` | 翻訳モデル (PLaMo 3 Translate) のダウンロード |
| `api.platform.preferredai.jp` | PLaMo API での翻訳 (利用者が設定して同意したときだけ) |
| `github.com` / `api.github.com` | Mac 版で、PDF の翻訳に使う PdfCraft を利用者が入れるときのダウンロード |

## お問い合わせ

[GitHub の Issues](https://github.com/kempei/yacool/issues) からお知らせください。

## 変更

このポリシーを変えるときは、このページを更新します。

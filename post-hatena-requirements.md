# post-hatena.el 要件定義

## 概要

Emacsバッファから直接はてなブログへ記事を投稿するElispパッケージ。
日常的な日記執筆のワークフローを変えず、`M-x post-hatena` 一発で投稿できることを目指す。

## バッファフォーマット（入力仕様）

バッファ先頭に以下のヘッダを持つテキストファイル。本文の記法ははてなブログ側の設定に準ずる（マークダウン等）。

```
2026-02-26 17:28
#title: 文系の調査をする人は AI とどう付き合っていくのか
#category: 研究, AI
# 使えるようになるまで
まず使えるようにならないと無理だと思う。
```

### ヘッダ仕様

| 行 | 書式 | 必須 | 説明 |
|---|---|---|---|
| 1行目 | `YYYY-MM-DD HH:MM` | 必須 | 記事の日付（updated要素に使用） |
| 2行目 | `#title: タイトル文字列` | 必須 | 記事タイトル |
| 3行目以降（オプション） | `#category: カテゴリ1, カテゴリ2` | 任意 | カンマ区切りでカテゴリ指定（複数可） |
| 3行目以降（オプション） | `#custom-url: slug-string` | 任意 | カスタムURL |

- `#` で始まるメタデータ行がヘッダ。`#title:` は必須、他は任意。
- ヘッダ行が終わった後（`#` で始まらない最初の行、ただし空行は飛ばす）が本文開始。
- **注意**: 本文中の `#` は見出し（マークダウン）なのでヘッダとして解釈しない。ヘッダは連続する `#key: value` 形式の行のみ。1行目の日付行の直後から、`#key: value` パターンに一致しない行が出現するまでがヘッダ領域。

## インタラクティブコマンド

### `M-x post-hatena`

メインの投稿コマンド。実行すると以下のフローで動作する。

1. 現在のバッファからヘッダと本文をパースする
2. ミニバッファで投稿種別を聞く：
   - `publish` — 即時公開（デフォルト）
   - `draft` — 下書き保存
   - `schedule` — 予約投稿
3. `schedule` を選んだ場合、予約投稿日時をミニバッファで入力（`org-read-date` 風のインターフェース。デフォルト値はヘッダの日付）
4. 確認プロンプト: `"「<タイトル>」を <publish/draft/schedule (日時)> で投稿しますか？ (y/n)"` を表示
5. `y` で投稿実行。結果をミニバッファに表示（成功時: 記事URLを表示、`kill-ring` にもURLをコピー）

### `M-x post-hatena-draft`

`post-hatena` の下書き保存ショートカット。投稿種別の質問をスキップして直接下書き保存する。

## API通信仕様

### 認証方式

Basic認証を使用する（HTTPS必須、最もシンプル）。

- ユーザー名: はてなID
- パスワード: APIキー（はてなブログ詳細設定のAtomPub欄に記載）

### エンドポイント

```
POST https://blog.hatena.ne.jp/{はてなID}/{ブログID}/atom/entry
```

### リクエストXML

```xml
<?xml version="1.0" encoding="utf-8"?>
<entry xmlns="http://www.w3.org/2005/Atom"
       xmlns:app="http://www.w3.org/2007/app"
       xmlns:hatenablog="http://www.hatena.ne.jp/info/xmlns#hatenablog">
  <title>タイトル</title>
  <author><name>はてなID</name></author>
  <content type="text/plain">
    本文
  </content>
  <updated>2026-02-26T17:28:00+09:00</updated>
  <category term="カテゴリ1" />
  <category term="カテゴリ2" />
  <app:control>
    <app:draft>{yes | no}</app:draft>
    <hatenablog:scheduled>{yes | no}</hatenablog:scheduled>
  </app:control>
  <hatenablog:custom-url>slug-string</hatenablog:custom-url>
</entry>
```

### 投稿種別ごとのパラメータ

| 種別 | app:draft | hatenablog:scheduled | updated |
|---|---|---|---|
| publish（即時公開） | no | 省略 | ヘッダの日付 |
| draft（下書き） | yes | 省略 | ヘッダの日付 |
| schedule（予約投稿） | yes | yes | ユーザー指定の予約日時 |

### レスポンス処理

- 201 Created → 成功。レスポンスXMLから `<link rel="alternate">` のhref属性を取得して記事URLとする
- 401 Unauthorized → 認証エラーメッセージ表示
- 400 Bad Request → リクエスト不正メッセージ表示
- その他 → HTTPステータスコードとともにエラー表示

## 設定変数（defcustom）

```elisp
(defgroup post-hatena nil
  "Post to Hatena Blog from Emacs."
  :group 'applications
  :prefix "post-hatena-")

(defcustom post-hatena-hatena-id nil
  "はてなID。"
  :type 'string)

(defcustom post-hatena-blog-id nil
  "ブログID（ブログのドメイン。例: example.hatenablog.com）。"
  :type 'string)

(defcustom post-hatena-api-key nil
  "AtomPub APIキー。
直接記述を避けたい場合は `auth-source' 経由での取得も可。"
  :type 'string)

(defcustom post-hatena-default-timezone "+09:00"
  "updated要素に付与するタイムゾーンオフセット。"
  :type 'string)
```

### auth-source 対応

`post-hatena-api-key` が nil の場合、`auth-source` から取得を試みる。
`~/.authinfo.gpg` に以下のような行を書いておけば安全に管理できる：

```
machine blog.hatena.ne.jp login はてなID password APIキー
```

取得ロジック:

```elisp
(or post-hatena-api-key
    (auth-source-pick-first-password
     :host "blog.hatena.ne.jp"
     :user post-hatena-hatena-id))
```

## 技術的な実装方針

### HTTP通信

`url.el`（Emacs組み込み）を使用する。外部依存なし。

```elisp
(let ((url-request-method "POST")
      (url-request-extra-headers
       `(("Content-Type" . "application/xml")
         ("Authorization" . ,(concat "Basic " (base64-encode-string
                                                (concat hatena-id ":" api-key))))))
      (url-request-data (encode-coding-string xml-body 'utf-8)))
  (url-retrieve-synchronously endpoint))
```

### XMLの構築

`format` による文字列テンプレートで十分。xml.elやdom.elは不要。
ただし本文中の `<`, `>`, `&` はXMLエスケープが必要:

```elisp
(defun post-hatena--xml-escape (str)
  (replace-regexp-in-string
   "&" "&amp;"
   (replace-regexp-in-string
    "<" "&lt;"
    (replace-regexp-in-string ">" "&gt;" str))))
```

### レスポンスXMLのパース

`xml-parse-region` でパースし、`<link rel="alternate">` のhref属性を取得する。

## 制約事項・注意点

1. **「公開と同時にシェアする」はAPI非対応**
   AtomPub APIにシェア機能のパラメータは存在しない。必要であればはてなブログのWeb管理画面から「外部サービス連携」で自動シェア設定を有効にしておくことで代替する（投稿時に自動でシェアされる設定がWeb側にあればそれを使う）。

2. **記法の解釈はブログの設定に従う**
   `content type="text/plain"` で送ると、ブログに設定された記法（マークダウン、はてな記法、見たまま）として解釈される。パッケージ側で記法変換は行わない。

3. **画像アップロードは対象外**
   はてなフォトライフAPIは別APIなのでスコープ外。画像はURLで参照する前提。

## ファイル構成

```
post-hatena.el    — パッケージ本体（単一ファイル）
```

## use-package での設定例

```elisp
(use-package post-hatena
  :commands (post-hatena post-hatena-draft)
  :custom
  (post-hatena-hatena-id "your-hatena-id")
  (post-hatena-blog-id "your-blog.hatenablog.com")
  ;; APIキーは ~/.authinfo.gpg で管理する場合は設定不要
  ;; (post-hatena-api-key "your-api-key")
  )
```

## 将来的な拡張（v2以降、今は実装しない）

- 既存記事の編集（メンバURIへのPUT）
- バッファにentry_idを埋め込んで更新と新規投稿を自動判別
- はてなフォトライフAPIとの連携による画像アップロード
- 投稿履歴の管理（ローカルにentry_id ↔ ファイルの対応を保存）

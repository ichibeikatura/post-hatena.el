# post-hatena.el

Emacs バッファからはてなブログへ直接記事を投稿する Elisp パッケージ。AtomPub API を使用し、外部依存なし（Emacs 組み込みの `url.el` のみ使用）。

## 機能

- `M-x post-hatena` — 投稿種別（即時公開 / 下書き / 予約投稿）を選択して投稿
- `M-x post-hatena-draft` — 下書き保存ショートカット
- 投稿成功時に記事 URL をミニバッファ表示 & kill-ring へコピー
- APIキーを `~/.authinfo.gpg` で安全管理（auth-source 対応）
- タイムアウト・リトライ付きの堅牢な HTTP 通信

## 必要環境

- Emacs 27.1 以上

## インストール

elpaca を使っている場合は以下を init ファイルに追加する。

```elisp
(use-package post-hatena
  :ensure (post-hatena
           :url "https://github.com/ichibeikatura/post-hatena.el")
  :commands (post-hatena post-hatena-draft)
  :custom
  (post-hatena-hatena-id "your-hatena-id")
  (post-hatena-blog-id "your-blog.hatenablog.com"))
```

elpaca を使っていない場合は `post-hatena.el` を任意のディレクトリに配置し、`:load-path` でそのパスを指定するか `(require 'post-hatena)` を追加する。

## APIキーの設定

APIキーの指定方法は2通りある。

### A. `~/.authinfo.gpg`（推奨）

```
machine blog.hatena.ne.jp login はてなID password APIキー
```

`auth-sources` 変数にファイルが含まれている必要がある。

```elisp
(setq auth-sources '("~/.authinfo.gpg"))
```

`post-hatena-api-key` は設定不要（nil のまま）。

### B. init ファイルに直接記述

```elisp
(setq post-hatena-api-key "your-api-key")
```

## バッファフォーマット

バッファ先頭にヘッダを記述し、続けて本文を書く。

```
2026-02-26 17:28
#title: 記事タイトル
#category: カテゴリ1, カテゴリ2
#custom-url: my-slug

本文をここから書く。

## 見出し

本文中の # はマークダウン見出しとして扱われ、
ヘッダとして誤認識されない。
```

| 行 | 書式 | 必須 |
|---|---|---|
| 1行目 | `YYYY-MM-DD HH:MM` | 必須 |
| 2行目 | `#title: タイトル` | 必須 |
| 任意 | `#category: カテゴリ1, カテゴリ2` | 任意 |
| 任意 | `#custom-url: slug-string` | 任意 |

- ヘッダ行が終わった後（`#key: value` 形式でない最初の行、ただし空行はスキップ）が本文開始。
- 本文の記法（マークダウン / はてな記法 / 見たまま）ははてなブログ側の設定に従う。

## 使い方

1. 上記フォーマットでバッファを開く
2. `M-x post-hatena` を実行
3. 投稿種別を選択（`publish` / `draft` / `schedule`）
4. `schedule` の場合は予約日時を入力（デフォルト: ヘッダの日付）
5. 確認プロンプトで `y` → 投稿完了、記事 URL が表示される

下書き保存だけなら `M-x post-hatena-draft` で種別選択をスキップできる。

## カスタマイズ変数

| 変数 | デフォルト | 説明 |
|---|---|---|
| `post-hatena-hatena-id` | `nil` | はてなID（必須） |
| `post-hatena-blog-id` | `nil` | ブログID（ドメイン全体、必須） |
| `post-hatena-api-key` | `nil` | APIキー（auth-source 使用時は不要） |
| `post-hatena-default-timezone` | `"+09:00"` | タイムゾーンオフセット |
| `post-hatena-request-timeout` | `60` | HTTP タイムアウト秒数 |
| `post-hatena-max-retries` | `3` | リトライ最大回数 |

## トラブルシューティング

### 1. `blog-id` はドメイン全体を指定する

`post-hatena-blog-id` には `cocolog-nifty` のような短いIDではなく、`cocolog-nifty.hatenablog.com` のようにブログのドメイン全体を指定する。

確認方法: はてなブログの「設定」→「詳細設定」→「AtomPub」欄のルートエンドポイント URL を参照する。

```
https://blog.hatena.ne.jp/{はてなID}/{ブログドメイン}/atom
                                      ^^^^^^^^^^^^^^^^
                                      ここがブログID
```

間違えると `404 Not Found` になる。

---

### 2. APIキーはログインパスワードとは別

はてなのログインパスワードではなく、「設定」→「詳細設定」→「AtomPub」欄に表示される専用のAPIキーを使う。メール投稿用キーと共用で、再発行すると変わる。

間違えると `401 Unauthorized` になる。

---

### 3. auth-source の設定

`~/.authinfo.gpg`（または `~/.authinfo`）を使う場合の注意点:

```
machine blog.hatena.ne.jp login はてなID password APIキー
```

- `auth-sources` 変数にファイルパスが含まれている必要がある:
  ```elisp
  (setq auth-sources '("~/.authinfo.gpg"))
  ```
- ファイルが存在しなくても `auth-source` はエラーを出さず黙って `nil` を返す。
- 設定変更後はキャッシュをクリアする:
  ```elisp
  (auth-source-forget-all-cached)
  ```
- `login` フィールドの値と `post-hatena-hatena-id` が完全一致している必要がある。

認証診断:

```elisp
(auth-source-pick-first-password :host "blog.hatena.ne.jp" :user "はてなID")
```

を評価して APIキーが返れば正常。`nil` が返る場合は設定を見直す。

---

### 4. `.authinfo.gpg` で GPG 復号エラーが出る（macOS）

`Inappropriate ioctl for device` のようなエラーが出る場合は pinentry の設定が必要。

**方法A: pinentry-mac を使う（推奨）**

```bash
brew install pinentry-mac
echo "pinentry-program /opt/homebrew/bin/pinentry-mac" >> ~/.gnupg/gpg-agent.conf
gpgconf --kill gpg-agent
```

**方法B: Emacs 内でパスフレーズを入力する**

`~/.gnupg/gpg-agent.conf` に以下を追加:

```
allow-loopback-pinentry
```

init ファイルに以下を追加:

```elisp
(setq epg-pinentry-mode 'loopback)
```

反映:

```bash
gpgconf --kill gpg-agent
```

---

### 5. 「公開と同時にシェアする」はAPI非対応

AtomPub API にこの機能のパラメータは存在しない。はてなブログの Web 管理画面「外部サービス連携」で自動シェア設定を有効にすることで代替する（Web 側で設定しておけば API 経由の投稿にも適用される）。

---

### 6. 認証の切り分け方法

`401 Unauthorized` が出たら curl で直接確認するのが早い:

```bash
curl -s -o /dev/null -w "%{http_code}" \
  -u "はてなID:APIキー" \
  "https://blog.hatena.ne.jp/はてなID/ブログID/atom/entry"
```

- `200` が返れば資格情報は正しい → Emacs 側の設定を見直す
- `401` が返れば資格情報が間違っている → はてなID・APIキー・ブログID を確認する

## 制約事項

- 画像アップロード非対応（はてなフォトライフ API はスコープ外。画像は URL 参照で）
- 既存記事の編集非対応（新規投稿のみ）
- 本文の記法変換非対応（ブログ側の設定に委ねる）

## ライセンス

MIT

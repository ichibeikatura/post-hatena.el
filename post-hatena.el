;;; post-hatena.el --- Post to Hatena Blog via AtomPub API -*- lexical-binding: t; -*-

;; Author: ichibeikatura
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: hatena blog
;; URL: https://blog.hatena.ne.jp/

;;; Commentary:

;; Emacs バッファからはてなブログへ記事を投稿するパッケージ。
;;
;; バッファの先頭に以下のヘッダを記述する:
;;
;;   2026-02-26 17:28
;;   #title: 記事タイトル
;;   #category: カテゴリ1, カテゴリ2
;;   #custom-url: slug-string
;;
;; その後に本文を書く。
;;
;; M-x post-hatena       投稿種別を選択して投稿
;; M-x post-hatena-draft 下書き保存
;;
;; 設定例 (use-package):
;;
;;   (use-package post-hatena
;;     :commands (post-hatena post-hatena-draft)
;;     :custom
;;     (post-hatena-hatena-id "your-hatena-id")
;;     (post-hatena-blog-id "your-blog.hatenablog.com"))
;;
;; APIキーは ~/.authinfo.gpg で管理できる:
;;
;;   machine blog.hatena.ne.jp login your-hatena-id password your-api-key

;;; Code:

(require 'url)
(require 'auth-source)

;;; Customization

(defgroup post-hatena nil
  "Post to Hatena Blog from Emacs."
  :group 'applications
  :prefix "post-hatena-")

(defcustom post-hatena-hatena-id nil
  "はてなID。"
  :group 'post-hatena
  :type '(choice (const nil) string))

(defcustom post-hatena-blog-id nil
  "ブログID（ブログのドメイン。例: example.hatenablog.com）。"
  :group 'post-hatena
  :type '(choice (const nil) string))

(defcustom post-hatena-api-key nil
  "AtomPub APIキー。
直接記述を避けたい場合は `auth-source' 経由での取得も可。
nil の場合、~/.authinfo.gpg から自動取得を試みる。"
  :group 'post-hatena
  :type '(choice (const nil) string))

(defcustom post-hatena-default-timezone "+09:00"
  "updated 要素に付与するタイムゾーンオフセット。"
  :group 'post-hatena
  :type 'string)

(defcustom post-hatena-request-timeout 60
  "HTTP リクエストのタイムアウト秒数。"
  :group 'post-hatena
  :type 'integer)

(defcustom post-hatena-max-retries 3
  "HTTP リクエスト失敗時の最大リトライ回数。"
  :group 'post-hatena
  :type 'integer)

;;; Internal helpers

(defun post-hatena--xml-escape (str)
  "STR 内の XML 特殊文字をエスケープして返す。"
  (replace-regexp-in-string
   "&" "&amp;"
   (replace-regexp-in-string
    "<" "&lt;"
    (replace-regexp-in-string ">" "&gt;" str))))

(defun post-hatena--get-api-key ()
  "API キーを返す。
`post-hatena-api-key' が nil なら auth-source から取得を試みる。"
  (or post-hatena-api-key
      (auth-source-pick-first-password
       :host "blog.hatena.ne.jp"
       :user post-hatena-hatena-id)))

(defun post-hatena--format-datetime (date-str)
  "DATE-STR（\"YYYY-MM-DD HH:MM\"）を ISO 8601 形式に変換する。
タイムゾーンは `post-hatena-default-timezone' を使用する。"
  (let* ((parts (split-string date-str " "))
         (date (car parts))
         (time (cadr parts)))
    (format "%sT%s:00%s" date time post-hatena-default-timezone)))

(defun post-hatena--parse-buffer ()
  "現在のバッファをパースしてエントリ情報の plist を返す。

返り値のキー: :date :title :categories :custom-url :body

パース失敗時はエラーをシグナルする。"
  (let* ((content (buffer-substring-no-properties (point-min) (point-max)))
         (lines (split-string content "\n"))
         (date-line (car lines))
         title
         categories
         custom-url
         (i 1)
         body-start-index)
    ;; 1行目: 日付（必須）
    (unless (string-match
             "^[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\} [0-9]\\{2\\}:[0-9]\\{2\\}"
             date-line)
      (error "1行目が日付形式（YYYY-MM-DD HH:MM）ではありません: %s" date-line))
    ;; 2行目以降: ヘッダ行をパース
    ;; "#key: value" 形式の行がヘッダ。空行はスキップ。
    ;; それ以外の行が出現した時点で本文開始。
    (catch 'body-found
      (while (< i (length lines))
        (let ((line (nth i lines)))
          (cond
           ;; 空行: スキップ
           ((string-match "^[[:space:]]*$" line)
            (setq i (1+ i)))
           ;; ヘッダ行: "#key: value" パターン
           ((string-match "^#\\([a-z-]+\\):[[:space:]]*\\(.*\\)$" line)
            (let ((key (match-string 1 line))
                  (val (string-trim (match-string 2 line))))
              (cond
               ((string= key "title")
                (setq title val))
               ((string= key "category")
                (setq categories
                      (mapcar #'string-trim (split-string val ","))))
               ((string= key "custom-url")
                (setq custom-url val))))
            (setq i (1+ i)))
           ;; それ以外: 本文開始
           (t
            (setq body-start-index i)
            (throw 'body-found nil))))
      ;; ループ正常終了: ヘッダのみでボディなし
      (setq body-start-index i)))
    ;; タイトル必須チェック
    (unless title
      (error "#title が見つかりません"))
    (list :date date-line
          :title title
          :categories (or categories '())
          :custom-url custom-url
          :body (string-join (nthcdr body-start-index lines) "\n"))))

(defun post-hatena--build-category-xml (categories)
  "CATEGORIES（文字列リスト）から category XML 断片を返す。"
  (if categories
      (concat
       (mapconcat
        (lambda (cat)
          (format "  <category term=\"%s\" />" (post-hatena--xml-escape cat)))
        categories "\n")
       "\n")
    ""))

(defun post-hatena--build-xml (entry hatena-id post-type scheduled-datetime)
  "AtomPub リクエスト用 XML 文字列を構築して返す。

ENTRY: `post-hatena--parse-buffer' の返り値 plist
HATENA-ID: はてなID 文字列
POST-TYPE: \\='publish | \\='draft | \\='schedule
SCHEDULED-DATETIME: schedule 時の予約日時 ISO 8601 文字列（他は nil）"
  (let* ((title    (post-hatena--xml-escape (plist-get entry :title)))
         (body     (post-hatena--xml-escape (plist-get entry :body)))
         (updated  (if (eq post-type 'schedule)
                       scheduled-datetime
                     (post-hatena--format-datetime (plist-get entry :date))))
         (draft    (if (eq post-type 'publish) "no" "yes"))
         (cat-xml  (post-hatena--build-category-xml (plist-get entry :categories)))
         (ctrl-xml (if (eq post-type 'schedule)
                       (format "  <app:control>\n    <app:draft>%s</app:draft>\n    <hatenablog:scheduled>yes</hatenablog:scheduled>\n  </app:control>" draft)
                     (format "  <app:control>\n    <app:draft>%s</app:draft>\n  </app:control>" draft)))
         (curl-xml (if (plist-get entry :custom-url)
                       (format "  <hatenablog:custom-url>%s</hatenablog:custom-url>\n"
                               (post-hatena--xml-escape (plist-get entry :custom-url)))
                     "")))
    (format (concat "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
                    "<entry xmlns=\"http://www.w3.org/2005/Atom\"\n"
                    "       xmlns:app=\"http://www.w3.org/2007/app\"\n"
                    "       xmlns:hatenablog=\"http://www.hatena.ne.jp/info/xmlns#hatenablog\">\n"
                    "  <title>%s</title>\n"
                    "  <author><name>%s</name></author>\n"
                    "  <content type=\"text/plain\">%s</content>\n"
                    "  <updated>%s</updated>\n"
                    "%s"
                    "%s\n"
                    "%s"
                    "</entry>")
            title
            hatena-id
            body
            updated
            cat-xml
            ctrl-xml
            curl-xml)))

(defun post-hatena--extract-alternate-url ()
  "現在のバッファ（HTTP レスポンス）から `<link rel=\"alternate\">` の href 属性を返す。
見つからない場合は nil。"
  (goto-char (point-min))
  ;; HTTP ヘッダをスキップ
  (when (re-search-forward "\r?\n\r?\n" nil t)
    (let ((body (buffer-substring (point) (point-max))))
      (with-temp-buffer
        (insert body)
        (goto-char (point-min))
        ;; rel="alternate" が前に来るパターン
        (cond
         ((re-search-forward
           "<link[^>]+rel=\"alternate\"[^>]+href=\"\\([^\"]+\\)\""
           nil t)
          (match-string 1))
         ;; href が前に来るパターン
         ((progn (goto-char (point-min))
                 (re-search-forward
                  "<link[^>]+href=\"\\([^\"]+\\)\"[^>]+rel=\"alternate\""
                  nil t))
          (match-string 1)))))))

(defun post-hatena--handle-response ()
  "現在のバッファのHTTPレスポンスを処理する。
201 Created なら記事 URL 文字列を返す。それ以外はエラーをシグナルする。"
  (goto-char (point-min))
  (let ((status-line (buffer-substring (point) (line-end-position))))
    (cond
     ((string-match "\\b201\\b" status-line)
      (post-hatena--extract-alternate-url))
     ((string-match "\\b401\\b" status-line)
      (error "認証エラー（401）: はてなID または APIキーを確認してください"))
     ((string-match "\\b400\\b" status-line)
      (error "リクエストエラー（400）: リクエストの内容を確認してください"))
     (t
      (error "投稿に失敗しました: %s" (string-trim status-line))))))

(defun post-hatena--post (xml-body hatena-id api-key blog-id)
  "XML-BODY をはてなブログ AtomPub API に POST する。
成功時は記事の URL 文字列を返す。失敗時はエラーをシグナルする。
ネットワークエラー時は `post-hatena-max-retries' 回までリトライする。"
  (let* ((endpoint (format "https://blog.hatena.ne.jp/%s/%s/atom/entry"
                           hatena-id blog-id))
         (url-request-method "POST")
         (url-request-extra-headers
          `(("Content-Type"  . "application/xml; charset=utf-8")
            ("Authorization" . ,(concat "Basic "
                                        (base64-encode-string
                                         (concat hatena-id ":" api-key) t)))))
         (url-request-data (encode-coding-string xml-body 'utf-8))
         (attempts 0)
         response-buffer)
    (while (and (null response-buffer) (< attempts post-hatena-max-retries))
      (setq attempts (1+ attempts))
      (condition-case err
          (let ((buf (url-retrieve-synchronously
                      endpoint t nil post-hatena-request-timeout)))
            (if buf
                (setq response-buffer buf)
              (if (< attempts post-hatena-max-retries)
                  (message "post-hatena: タイムアウト、リトライ中 (%d/%d)..."
                           attempts post-hatena-max-retries)
                (error "HTTP リクエストが %d 回の試行後にタイムアウトしました"
                       post-hatena-max-retries))))
        (error
         (if (< attempts post-hatena-max-retries)
             (message "post-hatena: エラー: %s、リトライ中 (%d/%d)..."
                      (error-message-string err) attempts post-hatena-max-retries)
           (signal (car err) (cdr err))))))
    (unless response-buffer
      (error "HTTP リクエストが %d 回の試行後に失敗しました" post-hatena-max-retries))
    (with-current-buffer response-buffer
      (unwind-protect
          (post-hatena--handle-response)
        (kill-buffer response-buffer)))))

(defun post-hatena--read-scheduled-datetime (default-date-str)
  "DEFAULT-DATE-STR（\"YYYY-MM-DD HH:MM\"）を初期値として予約日時をミニバッファで読む。
ISO 8601 形式の文字列を返す。"
  (let* ((prompt (format "予約日時 (YYYY-MM-DD HH:MM) [%s]: " default-date-str))
         (input  (string-trim (read-string prompt nil nil default-date-str))))
    (unless (string-match
             "^[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\} [0-9]\\{2\\}:[0-9]\\{2\\}$"
             input)
      (error "日時形式が不正です: %s（YYYY-MM-DD HH:MM で入力してください）" input))
    (post-hatena--format-datetime input)))

(defun post-hatena--confirm-label (post-type scheduled-datetime)
  "POST-TYPE と SCHEDULED-DATETIME から確認プロンプト用の種別ラベルを返す。"
  (pcase post-type
    ('publish  "即時公開")
    ('draft    "下書き保存")
    ('schedule (format "予約投稿 (%s)" scheduled-datetime))
    (_         (symbol-name post-type))))

;;; Interactive commands

;;;###autoload
(defun post-hatena (&optional post-type)
  "現在のバッファをはてなブログに投稿する。

POST-TYPE が nil の場合、投稿種別（publish/draft/schedule）をミニバッファで選択する。
投稿成功時は記事 URL をミニバッファに表示し、kill-ring にコピーする。"
  (interactive)
  (unless post-hatena-hatena-id
    (error "`post-hatena-hatena-id' が設定されていません"))
  (unless post-hatena-blog-id
    (error "`post-hatena-blog-id' が設定されていません"))
  (let* ((entry (post-hatena--parse-buffer))
         (type  (or post-type
                    (intern (completing-read
                             "投稿種別: "
                             '("publish" "draft" "schedule")
                             nil t nil nil "publish"))))
         (scheduled-datetime
          (when (eq type 'schedule)
            (post-hatena--read-scheduled-datetime
             (format-time-string "%Y-%m-%d %H:%M" (current-time)))))
         (label   (post-hatena--confirm-label type scheduled-datetime))
         (title   (plist-get entry :title))
         (api-key (post-hatena--get-api-key)))
    (unless api-key
      (error "APIキーが見つかりません。`post-hatena-api-key' か ~/.authinfo.gpg を設定してください"))
    (if (not (y-or-n-p (format "「%s」を %s で投稿しますか？ " title label)))
        (message "投稿をキャンセルしました")
      (message "投稿中...")
      (let* ((xml (post-hatena--build-xml entry post-hatena-hatena-id type scheduled-datetime))
             (url (post-hatena--post xml post-hatena-hatena-id api-key post-hatena-blog-id)))
        (if url
            (progn
              (kill-new url)
              (message "投稿完了: %s（URLをkill-ringにコピーしました）" url))
          (message "投稿完了（URLを取得できませんでした）"))))))

;;;###autoload
(defun post-hatena-draft ()
  "現在のバッファをはてなブログに下書き保存する。
`post-hatena' の投稿種別選択をスキップするショートカット。"
  (interactive)
  (post-hatena 'draft))

(provide 'post-hatena)

;;; post-hatena.el ends here

(let ((ql (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname))))
  (if (probe-file ql) (load ql) (error "Quicklisp not found")))

(ql:quickload '(:hunchentoot :cl-who :cl-mysql :alexandria))

(defpackage :zip-search
  (:use :cl :hunchentoot :cl-who :cl-mysql)
  (:shadowing-import-from :cl-who :escape-string))

(in-package :zip-search)

;; html-modeを明示的に指定
(setf (cl-who:html-mode) :html5)

;; --- DB処理: 7桁の郵便番号を確認してゴミ（メタデータ）を排除する ---
(defun fetch-data (sql)
  (let ((conn (connect :user "cocozip" :password "BB4-QerHVORyNIzr" :database "zipcode_db" :socket "/var/run/mysqld/mysqld.sock")))
    (unwind-protect
         (handler-case
             (let* ((query-result (query sql))
                    ;; 1. 一旦フラットなリストにする
                    (flat-list (alexandria:flatten (first query-result)))
                    (records nil))
               ;; 2. 4つずつ切り出し、先頭が「7桁の数字」の場合のみレコードとして採用
               (loop for i from 0 below (length flat-list) by 4
                     for chunk = (subseq flat-list i (min (+ i 4) (length flat-list)))
                     when (and (= (length chunk) 4)
                               (stringp (first chunk))
                               (= (length (first chunk)) 7)
                               (every #'digit-char-p (first chunk)))
                     do (push chunk records))
               (nreverse records))
           (error (c) (format t "DB Error: ~A~%" c) nil))
      (disconnect conn))))

;; --- UI生成 ---
(defun render-page (q addr records)
  (with-html-output-to-string (s nil :prologue t :indent t)
    (:html :lang "ja"
      (:head
        (:meta :charset "utf-8")
        (:title "Common Lisp DB サービス")
        (:link :rel "icon" :href "https://common-lisp.net/static/imgs/lisplogo.png" :type "image/png")
        (:style "
          body { margin:0; font-family:sans-serif; background-color:#f0f2f5; color:#333; }
          .header { background-color:#1a1a1a; color:white; padding:0 30px; display:flex; align-items:center; justify-content:space-between; height:70px; }
          
          /* 新規追加: ナビゲーションボタンのスタイル */
          .nav-btn {
              display: inline-flex;
              align-items: center;
              padding: 6px 16px;
              margin-right: 12px;
              border-radius: 20px;
              text-decoration: none;
              font-size: 13px;
              font-weight: bold;
              color: white;
              border: 1px solid rgba(255, 255, 255, 0.4);
              background-color: rgba(255, 255, 255, 0.1);
              transition: all 0.2s ease;
          }
          .nav-btn:hover {
              background-color: white;
              color: #007d9c;
              transform: translateY(-1px);
          }

          .container { padding:40px; max-width:1000px; margin:0 auto; }
          .card { background:white; padding:25px; border-radius:8px; box-shadow:0 4px 6px rgba(0,0,0,0.1); margin-bottom:20px; }
          .search-btn { width:100%; padding:12px; background-color:#339933; color:white; border:none; border-radius:4px; cursor:pointer; font-weight:bold; margin-top:10px; font-size:16px; }
          input[type='text'] { width:100%; box-sizing:border-box; padding:12px; border:1px solid #ddd; border-radius:4px; font-size:16px; }
          table { width:100%; border-collapse:collapse; background:white; }
          td { border-bottom:1px solid #eee; padding:15px; vertical-align:middle; }
          .btn-box { display:flex; gap:8px; justify-content:flex-end; }
          .action-btn { padding:8px 14px; border-radius:6px; font-weight:bold; cursor:pointer; color:white; border:none; font-size:13px; text-decoration:none; display:inline-block; }
          .maps-btn { background-color:#ea4335; }
          .ai-btn { background-color:#10a37f; }
          h2 { margin-top:0; color:#1a1a1a; }
        ")
        (:script :type "text/javascript"
          (str "
          function openMap(btn){
            var addr = btn.getAttribute('data-addr');
            window.open('https://www.google.com/maps/search/' + encodeURIComponent(addr), '_blank');
          }
          function openAI(btn){
            var addr = btn.getAttribute('data-addr');
            window.open('https://chatgpt.com/?q=' + encodeURIComponent(addr + ' について詳しく教えて'), '_blank');
          }
          ")))
      (:body
        (:div :class "header"
          (:div :style "display:flex; align-items:center;"
            (:img :src "https://common-lisp.net/static/imgs/lisplogo.png" :style "height:40px;margin-right:15px;")
            (:span :style "font-size:1.8rem; font-weight:bold;" "Common Lisp DB サービス"))
          
          ;; ロゴの左側にボタンを配置
          (:div :style "display:flex; align-items:center;"
            (:a :href "https://ja.wikipedia.org/wiki/Common_Lisp" :target "_blank" :class "nav-btn" "Info")
            (:a :href "/docs/readme.html" :class "nav-btn" "ReadMe")
            (:img :src "https://sv1.etech21.net/assets/eTech21.png" :style "height:35px;")))

        (:div :class "container"
          (:div :style "display:flex; gap:20px; margin-bottom:20px;"
            (:div :class "card" :style "flex:1;"
              (:h2 "住所検索")
              (:form :method "GET"
                (:input :type "text" :name "addr" :placeholder "例: 歌舞伎町" :value (or addr ""))
                (:button :type "submit" :class "search-btn" "住所から調べる")))
            (:div :class "card" :style "flex:1;"
              (:h2 "郵便番号検索")
              (:form :method "GET"
                (:input :type "text" :name "q" :placeholder "例: 1600021" :maxlength "7" :value (or q ""))
                (:button :type "submit" :class "search-btn" "番号から調べる"))))

          (if records
              (htm (:div :class "card"
                     (:h2 (str (format nil "検索結果 (~A件)" (length records))))
                     (:table
                       (dolist (rec records)
                         (let* ((zip (nth 0 rec))
                                (full (format nil "~A~A~A" (nth 1 rec) (nth 2 rec) (nth 3 rec))))
                           (htm (:tr
                                  (:td (:span :style "font-family:monospace; font-weight:bold; color:#5e5086;"
                                              (str (if (and (stringp zip) (= (length zip) 7))
                                                      (format nil "〒~A-~A" (subseq zip 0 3) (subseq zip 3))
                                                      (format nil "〒~A" (or zip ""))))))
                                  (:td (:span :style "font-size:1.1rem;" (str full)))
                                  (:td (:div :class "btn-box"
                                               (:button :class "action-btn maps-btn"
                                                      :data-addr full
                                                      :onclick "openMap(this)" "MAP")
                                               (:button :class "action-btn ai-btn"
                                                      :data-addr full
                                                      :onclick "openAI(this)" "AI"))))))))))
              (when (or q addr)
                (htm (:div :class "card" (:p "該当するデータが見つかりませんでした。"))))))))))

(define-easy-handler (index :uri "/") (q addr)
  (let ((records (cond
                   ((and q (> (length q) 0))
                    (fetch-data (format nil "SELECT zipcode, prefectures, city, town FROM zipcode WHERE zipcode LIKE '~A%' LIMIT 50" q)))
                   ((and addr (> (length addr) 0))
                    (fetch-data (format nil "SELECT zipcode, prefectures, city, town FROM zipcode WHERE CONCAT(prefectures, city, town) LIKE '%~A%' LIMIT 50" addr)))
                   (t nil))))
    (render-page q addr records)))

;; サーバー起動
(defvar *server* (make-instance 'easy-acceptor :port 8095))
(setf (acceptor-access-log-destination *server*) nil)
(start *server*)

;; 実行維持
(loop (sleep 10))

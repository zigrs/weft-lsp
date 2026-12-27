(in-package #:weft-lsp)

;; Kind numbers are LSP CompletionItemKind. Store the original source offsets
;; for navigation, and resolve documentation only for the returned candidates.
(defstruct entry name package (kind 3) detail doc symbol uri range exported macro (primary t))
(defvar *documents* (make-hash-table :test 'equal))
(defvar *project* (make-hash-table :test 'equal))
(defvar *project-root* nil)
(defvar *libraries* (make-hash-table :test 'equal))

(defun library (name)
  (or (gethash name *libraries*)
      (when (member name '("cl" "asdf" "uiop" "sb-ext" "sb-threads" "sb-thread" "sb-introspect")
                    :test #'equal)
        (let ((package (find-package (string-upcase name))) (entries nil))
          (when package
            (do-external-symbols (sym package)
              (let* ((mac (and (macro-function sym) t))
                     (kind (cond ((special-operator-p sym) 14) (mac 3)
                                 ((fboundp sym) 3) ((constantp sym) 21)
                                 ((boundp sym) 6) (t 7))))
                (push (make-entry :name (lower (symbol-name sym)) :kind kind :macro mac
                                  :symbol sym :package name) entries))))
          (setf (gethash name *libraries*) entries)))))

(defun signature (item)
  (or (entry-detail item)
      (setf (entry-detail item)
            (let* ((sym (entry-symbol item))
                   (args (and sym (fboundp sym)
                              (ignore-errors (sb-introspect:function-lambda-list sym)))))
              (if args
                  (let ((*package* (find-package :keyword)) (*print-case* :downcase)
                        (*print-pretty* nil) (*print-level* 4) (*print-length* 24))
                    (clip (format nil "(~A ~{~A~^ ~})" (entry-name item) args) 220))
                  (format nil "~A · ~A" (string-upcase (entry-package item))
                          (cond ((entry-macro item) "宏")
                                (t (case (entry-kind item) (6 "变量") (7 "类型") (14 "特殊操作符")
                                         (21 "常量") (t "函数"))))))))))

(defun description (item)
  (or (entry-doc item)
      (setf (entry-doc item)
            (let ((sym (entry-symbol item)))
              (clip (or (and sym (ignore-errors
                                   (documentation sym (case (entry-kind item)
                                                        ((6 21) 'variable) (7 'type) (t 'function))))) "")
                    420)))))

(defparameter *dsl*
  (loop for (name kind mac detail doc) in
        '(("deflow" 3 t "(deflow name (:title … :version 1 :params (…)) (task &key …) body…)" "定义可回放的工作流，支持结构化 :params，最终结果为字符串。")
          ("param" 3 nil "(param key &optional default)" "读取当前运行经类型校验的结构化工作流参数。")
          ("work" 3 nil "(work role title input &key agent session edits artifact boost schema timeout check)" "同名 :session 跨步复用。:edits t 申请隔离写入，:boost t 仅对 Agy 附加 /boost，:schema 强制结构化 JSON Schema 输出。")
          ("job" 3 nil "(job role title input &key agent session edits artifact boost schema timeout check)" "构造任务。支持 :schema 结构化输出；编辑和命令独占工作树。")
          ("parse-json" 3 nil "(parse-json text)" "严格解析单个 JSON 字符串为哈希表、向量或标量（供 :schema 节点下游消费）。")
          ("json-field" 3 nil "(json-field data &rest keys)" "按字符串、关键字或数组下标安全读取嵌套 JSON 字段。")
          ("shell" 3 nil "(shell title argv &key (timeout 300) (check t))" "在隔离工作树中运行参数列表。默认退出码 0 返回日志引用，非 0 停止；:check nil 时返回 EXIT_CODE、日志引用与首尾摘要供循环自愈。")
          ("artifact" 3 nil "(artifact path &key title)" "采集工作树内的相对路径，返回可回放的文件引用。")
          ("parallel" 3 nil "(parallel title &rest jobs)" "同时调度 1 到 16 项任务，按声明顺序返回结果。")
          ("decide" 3 t "(decide (title detail) (action label (note) body…) …)" "暂停等待用户选择。空参数表表示无需附加意见。")
          ("lines" 3 nil "(lines &rest parts)" "用换行连接非空文本。")
          ("note-lines" 3 nil "(note-lines note)" "将意见拆成非空行。")
          ("shorten" 3 nil "(shorten text &optional limit)" "按字符截短文本。"))
        collect (make-entry :name name :kind kind :macro mac :package "weft" :detail detail :doc doc)))

(defun bare-name (s)
  (let ((sep (position #\: s :from-end t)))
    (if sep (subseq s (1+ sep)) s)))

(defun keywords-for (context)
  (let* ((outer (first context))
         (inner (car (last context)))
         (call (bare-name (head inner)))
         (names (cond
                  ((member (head inner) '("work" "job" "weft:work" "weft:job") :test #'equal)
                   '(":agent" ":session" ":edits" ":artifact" ":boost" ":schema" ":shell" ":timeout" ":check"
                     ":codex" ":claude" ":agy" ":worker" ":autolith"
                     ":planner" ":coder" ":reviewer" ":reviewer-a" ":reviewer-b"
                     ":engineer" ":designer" ":tester" ":critic"))
                  ((member (head inner) '("shell" "weft:shell") :test #'equal) '(":timeout" ":check"))
                  ((member (head inner) '("artifact" "weft:artifact") :test #'equal) '(":title"))
                  ((and (member (head outer) '("deflow" "weft:deflow") :test #'equal)
                        (eq inner (third (parts outer))))
                   '(":title" ":description" ":sample" ":version" ":params"))
                  ((equal call "with-runtime")
                   '(":workers" ":backend" ":max-blocking-threads" ":max-blocking-queue" ":max-cached-buffer-bytes"))
                  ((member call '("with-async-file" "file-open") :test #'equal)
                   '(":direction" ":if-exists" ":if-does-not-exist" ":mode" ":io"))
                  ((equal call "map-concurrent") '(":limit" ":io"))
                  (t '(":max-lines" ":key" ":test" ":initial-value" ":from-end" ":start" ":end"
                       ":timeout" ":timeout-ms" ":io")))))
    (loop for name in names collect
      (make-entry :name name :kind 14 :detail "关键字" :package "keyword"))))

(defun define-entry (doc pkg form)
  (let* ((kind (head form)) (bare (bare-name kind)) (nodes (parts form))
         (raw-name (second nodes))
         (name (if (and raw-name (parts raw-name) (equal bare "defstruct"))
                   (first (parts raw-name))
                   raw-name))
         (args (third nodes))
         (code (document-text doc))
         (fn (member bare '("defun" "defmacro" "defgeneric" "defmethod"
                            "define-compiler-macro" "defasync")
                     :test #'equal)))
    (when (and name (plusp (length (word name)))
               (or fn (member bare '("defvar" "defconstant" "defparameter" "defclass" "defstruct"
                                     "deftype" "deflow" "define-condition")
                              :test #'equal)))
      (let* ((label (word name)) (a (and args (node-start args))) (b (and args (node-end args)))
             (detail (if (and fn args (< a (length code)) (char= (char code a) #\())
                         (format nil "(~A~A)" label
                                 (if (<= b (+ a 2)) ""
                                     (concatenate 'string " "
                                                  (subseq code (1+ a)
                                                          (min (length code) (1- b) (+ a 180))))))
                         kind))
             (body (fourth nodes)))
        (make-entry :name label :package pkg
                    :kind (cond (fn 3)
                                ((equal bare "defconstant") 21)
                                ((member bare '("defvar" "defparameter") :test #'equal) 6)
                                (t 7))
                    :macro (equal bare "defmacro")
                    :detail detail
                    :doc (when (and body (< (node-start body) (length code))
                                    (char= (char code (node-start body)) #\"))
                           (clip (word body) 420))
                    :uri (document-uri doc) :range (span doc (node-start name) (node-end name)))))))

(defun proto-entries (doc pkg form)
  (let ((h (head form)))
    (when (member h '("define-enum" "xev-proto:define-enum" "cl-xev/protobuf:define-enum"
                      "define-message" "xev-proto:define-message" "cl-xev/protobuf:define-message"
                      "define-service" "xev-grpc-proto:define-service" "cl-xev/grpc-protobuf:define-service")
                  :test #'equal)
      (let* ((nodes (parts form)) (name (second nodes)) (label (word name)))
        (when (and name (plusp (length label)))
          (let ((u (document-uri doc))
                (r (span doc (node-start name) (node-end name))))
            (cond
              ((member h '("define-enum" "xev-proto:define-enum" "cl-xev/protobuf:define-enum") :test #'equal)
               (list (make-entry :name label :package pkg :kind 7 :detail "define-enum" :uri u :range r :exported t)
                     (make-entry :name (format nil "~A-name" label) :package pkg :kind 3
                                 :detail (format nil "(~A-name number)" label) :uri u :range r :exported t :primary nil)
                     (make-entry :name (format nil "~A-number" label) :package pkg :kind 3
                                 :detail (format nil "(~A-number value)" label) :uri u :range r :exported t :primary nil)))
              ((member h '("define-message" "xev-proto:define-message" "cl-xev/protobuf:define-message") :test #'equal)
               (let* ((fields (cddr nodes))
                      (fnames (loop for f in fields for fn = (word (second (parts f)))
                                    when (plusp (length fn)) collect fn))
                      (oneofs nil)
                      (out (list
                            (make-entry :name label :package pkg :kind 7 :detail "define-message" :uri u :range r :exported t)
                            (make-entry :name (format nil "make-~A" label) :package pkg :kind 3
                                        :detail (clip (format nil "(make-~A~@[ &key ~{~A~^ ~}~])" label fnames) 220)
                                        :uri u :range r :exported t :primary nil)
                            (make-entry :name (format nil "~A-p" label) :package pkg :kind 3
                                        :detail (format nil "(~A-p object)" label) :uri u :range r :exported t :primary nil)
                            (make-entry :name (format nil "encode-~A" label) :package pkg :kind 3
                                        :detail (format nil "(encode-~A message &key max-bytes max-depth)" label)
                                        :uri u :range r :exported t :primary nil)
                            (make-entry :name (format nil "decode-~A" label) :package pkg :kind 3
                                        :detail (format nil "(decode-~A octets &key start end max-bytes max-depth max-items)" label)
                                        :uri u :range r :exported t :primary nil))))
                 (dolist (f fields (nreverse out))
                   (let* ((fnode (second (parts f))) (fn (word fnode)) (opt (fourth (parts f))))
                     (when (plusp (length fn))
                       (let ((fr (span doc (node-start fnode) (node-end fnode))))
                         (push (make-entry :name (format nil "~A-~A" label fn) :package pkg :kind 3
                                           :detail (format nil "(~A-~A message)" label fn)
                                           :uri u :range fr :exported t :primary nil) out)
                         (when (and opt (or (equal (word opt) ":optional") (equal (head opt) ":oneof")))
                           (push (make-entry :name (format nil "~A-has-~A-p" label fn) :package pkg :kind 3
                                             :detail (format nil "(~A-has-~A-p message)" label fn)
                                             :uri u :range fr :exported t :primary nil) out)
                           (push (make-entry :name (format nil "~A-clear-~A" label fn) :package pkg :kind 3
                                             :detail (format nil "(~A-clear-~A message)" label fn)
                                             :uri u :range fr :exported t :primary nil) out)
                           (when (equal (head opt) ":oneof")
                             (let ((group (at opt 1)))
                               (when (and (plusp (length group)) (not (member group oneofs :test #'equal)))
                                 (push group oneofs)
                                 (push (make-entry :name (format nil "~A-~A-case" label group) :package pkg :kind 3
                                                   :detail (format nil "(~A-~A-case message)" label group)
                                                   :uri u :range fr :exported t :primary nil) out)))))))))))
              (t
               (let* ((methods (cddr nodes))
                      (mnames (loop for m in methods for mn = (word (first (parts m)))
                                    when (plusp (length mn)) collect mn))
                      (out (list
                            (make-entry :name label :package pkg :kind 7 :detail "define-service" :uri u :range r :exported t)
                            (make-entry :name (format nil "~A-methods" label) :package pkg :kind 3
                                        :detail (clip (format nil "(~A-methods~@[ &key ~{~A~^ ~}~])" label mnames) 220)
                                        :uri u :range r :exported t :primary nil))))
                 (dolist (m methods (nreverse out))
                   (let* ((mnode (first (parts m))) (mn (word mnode)) (mode (word (fifth (parts m)))))
                     (when (plusp (length mn))
                       (let ((mr (span doc (node-start mnode) (node-end mnode)))
                             (sig (cond ((equal mode ":server") "client message consumer")
                                        ((equal mode ":client") "client producer")
                                        ((equal mode ":bidi") "client function")
                                        (t "client message"))))
                         (push (make-entry :name (format nil "~A-~A" label mn) :package pkg :kind 3
                                           :detail (format nil "(~A-~A ~A &key metadata timeout-ms max-message-bytes)"
                                                           label mn sig)
                                           :uri u :range mr :exported t :primary nil) out))))))))))))))

(defun parse-document (uri text version)
  (unless (and (stringp uri) (stringp text) (<= (length text) 1048576))
    (error "File must be UTF-8 Lisp source up to 1 Mi characters"))
  (multiple-value-bind (roots hidden) (scan text)
    (let ((doc (make-document :uri uri :text text :version version :lines (line-starts text)
                              :roots roots :hidden hidden))
          (pkg "cl-user"))
      (dolist (form roots doc)
        (cond ((in-package-p form) (setf pkg (package-id (at form 1))))
              ((defpackage-p form)
               (push (cons (package-id (at form 1)) (cddr (parts form))) (document-packages doc)))
              (t (let ((proto (proto-entries doc pkg form)))
                   (if proto
                       (dolist (item proto) (push item (document-definitions doc)))
                       (let ((entry (define-entry doc pkg form)))
                         (when entry (push entry (document-definitions doc))))))))))))

(defun documents ()
  ;; An unsaved buffer shadows the indexed version until didClose.
  (append (loop for doc being the hash-values of *documents* collect doc)
          (loop for uri being the hash-keys of *project* using (hash-value doc)
                unless (gethash uri *documents*) collect doc)))

(defun canonical-package (name)
  (let ((id (package-id name)))
    (or (loop for d in (documents)
              thereis (loop for (primary . clauses) in (document-packages d)
                            when (or (equal id primary)
                                     (loop for form in clauses
                                           thereis (and (equal (head form) ":nicknames")
                                                        (loop for nick in (rest (parts form))
                                                              thereis (equal id (package-id (word nick)))))))
                              return primary))
        id)))

(defun package-clauses (pkg key)
  (let ((canon (canonical-package pkg)))
    (loop for d in (documents)
          append (loop for (primary . clauses) in (document-packages d)
                       when (equal primary canon)
                         append (loop for form in clauses
                                      when (equal (head form) key) collect form)))))

(defun package-option (pkg key)
  (loop for form in (package-clauses pkg key)
        append (mapcar (lambda (f) (package-id (word f))) (rest (parts form)))))

(defun resolve-package (name from-pkg)
  (let ((id (package-id name)))
    (or (loop for form in (package-clauses from-pkg ":local-nicknames")
              thereis (loop for pair in (rest (parts form))
                            when (and (parts pair) (equal id (package-id (at pair 0)))
                                      (plusp (length (at pair 1))))
                              return (canonical-package (at pair 1))))
        (canonical-package id))))

(defun source-entries (pkg internal)
  (let* ((canon (canonical-package pkg))
         (exports (unless internal (package-option canon ":export"))))
    (loop for d in (documents) append
          (loop for item in (document-definitions d)
                when (and (equal (canonical-package (entry-package item)) canon)
                          (or internal (entry-exported item)
                              (member (entry-name item) exports :test #'equal)))
                  collect item))))

(defun imported-entries (pkg)
  (let ((canon (canonical-package pkg)))
    (loop for key in '(":import-from" ":shadowing-import-from")
          append (loop for form in (package-clauses canon key)
                       for nodes = (rest (parts form))
                       for from = (and nodes (resolve-package (word (first nodes)) canon))
                       for names = (mapcar (lambda (n) (package-id (word n))) (rest nodes))
                       when (and from names)
                         append (loop for item in (append (source-entries from t) (library from))
                                      when (member (entry-name item) names :test #'equal)
                                        collect item)))))

(defun local-entries (doc context offset)
  (let ((items nil))
    (labels ((local (node &optional (kind 6))
               (let ((s (word node)))
                 (when (and (plusp (length s)) (not (find (char s 0) ":&#\""))
                            (< (node-end node) offset))
                   (push (make-entry :name s :kind kind :package "local" :uri (document-uri doc)
                                     :detail (if (= kind 3) "局部函数" "局部变量")
                                     :range (span doc (node-start node) (node-end node))) items))))
             (local-pattern (node &optional (kind 6))
               (when node
                 (if (parts node)
                     (dolist (child (parts node)) (local-pattern child kind))
                     (unless (member (word node)
                                     '("." "&optional" "&rest" "&key" "&body" "&aux"
                                       "&whole" "&environment" "&allow-other-keys")
                                     :test #'equal)
                       (local node kind)))))
             (params (args)
               (dolist (p (parts args))
                 (if (parts p)
                     (let ((first-part (first (parts p))))
                       (if (parts first-part)
                           (local (second (parts first-part)))
                           (local first-part)))
                     (local-pattern p))))
             (after-args (args) (when (and args (<= (node-end args) offset)) (params args))))
      (loop for tail on context for form = (car tail) for h = (head form)
            for bare = (bare-name h)
            for children = (parts form) for args = (second children)
            do (cond
                 ((member bare '("defun" "defmacro" "defmethod" "defasync") :test #'equal)
                  (after-args (third children)))
                 ((member h '("deflow" "weft:deflow") :test #'equal) (after-args (fourth children)))
                 ((member bare '("lambda" "async-lambda") :test #'equal) (after-args args))
                 ((equal bare "destructuring-bind")
                  (when (and args (<= (node-end args) offset) (not (eq (second tail) (third children))))
                    (local-pattern args)))
                 ((equal bare "multiple-value-bind")
                  (when (not (eq (second tail) (third children))) (after-args args)))
                 ((member bare '("let" "let*" "flet" "labels" "macrolet") :test #'equal)
                  (dolist (binding (parts args))
                    (let ((fn (member bare '("flet" "labels" "macrolet") :test #'equal)))
                      (when (or (<= (node-end args) offset) (equal bare "labels")
                                (and (equal bare "let*") (<= (node-end binding) offset)))
                        (local (if (parts binding) (first (parts binding)) binding) (if fn 3 6)))
                      (when (and fn (eq binding (third tail))) (after-args (second (parts binding)))))))
                 ((member bare '("dolist" "dotimes" "with-open-file" "with-open-stream"
                                 "with-input-from-string" "with-output-to-string"
                                 "with-open-socket" "with-udp-socket" "with-async-file"
                                 "with-task-group" "with-runtime" "with-http-stream"
                                 "with-websocket" "with-client" "with-stream"
                                 "with-buffered-writer" "with-async-mutex"
                                 "with-async-semaphore")
                          :test #'equal)
                  (when (and args (parts args) (<= (node-end args) offset))
                    (local (first (parts args)))))
                 ((equal bare "loop")
                  (loop with in-with = nil
                        for (op var next) on (rest children)
                        for kw = (word op)
                        do (cond
                             ((member kw '("for" "as" "into") :test #'equal)
                              (setf in-with nil)
                              (local-pattern var))
                             ((equal kw "with")
                              (setf in-with t)
                              (local-pattern var))
                             ((and (equal kw "and")
                                   (or in-with
                                       (member (word next)
                                               '("=" "in" "on" "across" "from" "downfrom" "upfrom"
                                                 "below" "above" "to" "upto" "downto" "being")
                                               :test #'equal)))
                              (local-pattern var))
                             ((member kw '("do" "doing" "when" "unless" "if" "while" "until"
                                           "repeat" "collect" "collecting" "append" "appending"
                                           "nconc" "nconcing" "sum" "summing" "count" "counting"
                                           "maximize" "maximizing" "minimize" "minimizing"
                                           "return" "finally" "initially" "thereis" "always" "never")
                                      :test #'equal)
                              (setf in-with nil)))))
                 ((member h '("decide" "weft:decide") :test #'equal)
                  (let ((clause (second tail)))
                    (when (member clause (cddr children)) (after-args (third (parts clause))))))))
      items)))

(defun all-visible (doc offset prefix)
  "Return candidates in scope priority order and the prefix to preserve."
  (let* ((context (surrounding doc offset))
         (pkg (canonical-package (package-at doc offset)))
         (sep (position #\: prefix :from-end t))
         (target (if sep (resolve-package (subseq prefix 0 (position #\: prefix)) pkg) pkg))
         (internal (or (null sep) (and (plusp sep) (char= #\: (char prefix (1- sep)))))))
    (cond
      ((eql sep 0) (values (keywords-for context) ""))
      (sep (values (append (source-entries target internal)
                           (when (equal target "weft") *dsl*) (library target))
                   (subseq prefix 0 (1+ sep))))
      (t (let ((uses (mapcar (lambda (u) (resolve-package u pkg)) (package-option pkg ":use"))))
           (values
            (append (local-entries doc context offset)
                    (source-entries pkg t)
                    (imported-entries pkg)
                    (when (or (equal pkg "weft") (member "weft" uses :test #'equal)
                              (some (lambda (n) (equal (bare-name (head n)) "deflow")) context))
                      *dsl*)
                    (loop for used in uses unless (equal used "cl")
                          append (source-entries used nil))
                    (library "cl"))
            ""))))))

(defun candidates (doc offset prefix &key exact)
  (multiple-value-bind (items qualifier) (all-visible doc offset prefix)
    (let ((seen (make-hash-table :test 'equal)) (result nil)
          (search (lower (subseq prefix (length qualifier)))))
      (dolist (item items)
        (let ((name (entry-name item)))
          (when (and (if exact (equal name search) (starts search name))
                     (not (gethash name seen)))
            (setf (gethash name seen) t)
            (push item result))))
      (values (stable-sort (nreverse result) #'<
                           :key (lambda (entry)
                                  (+ (cond ((equal (entry-name entry) search) -100)
                                           ((equal (entry-package entry) "local") 0)
                                           ((entry-uri entry) 100)
                                           ((equal (entry-package entry) "weft") 200)
                                           (t 300))
                                     (min (length (entry-name entry)) 90))))
              qualifier))))

(defun completions (doc offset)
  (when (hidden-p doc offset) (return-from completions #()))
  (multiple-value-bind (a b) (word-bounds (document-text doc) offset)
    (declare (ignore b))
    (let* ((prefix (subseq (document-text doc) a offset))
           (bare (subseq prefix (1+ (or (position #\: prefix :from-end t) -1))))
           (uppercase (and (some #'upper-case-p bare) (not (some #'lower-case-p bare))))
           (range (span doc a offset)))
      (multiple-value-bind (items qualifier) (candidates doc offset prefix)
        (obj "isIncomplete" (not (null (nthcdr 120 items)))
             "items" (coerce
              (loop for item in items for index below 120
                    for name = (entry-name item)
                    for label = (concatenate 'string qualifier (if uppercase (string-upcase name) name))
                    collect (obj "label" label "kind" (entry-kind item)
                                 "detail" (signature item) "documentation" (description item)
                                 "sortText" (format nil "~3,'0D" index)
                                 "textEdit" (obj "range" range "newText" label)))
              'vector))))))

(defun symbol-at (doc offset)
  (unless (hidden-p doc offset)
    (multiple-value-bind (a b) (word-bounds (document-text doc) offset)
      (when (< a b) (first (candidates doc offset (subseq (document-text doc) a b) :exact t))))))

(defun hover (doc offset)
  (let ((item (symbol-at doc offset)))
    (if item
        (obj "contents" (obj "kind" "plaintext"
                             "value" (format nil "~A~%~A" (signature item) (description item))))
        :null)))

(defun definition (doc offset)
  (let ((item (symbol-at doc offset)))
    (if (and item (entry-uri item))
        (obj "uri" (entry-uri item) "range" (entry-range item))
        :null)))

(defun signature-help (doc offset)
  (let* ((call (car (last (surrounding doc offset))))
         (item (and call (not (hidden-p doc offset))
                    (first (candidates doc offset (head call) :exact t)))))
    (if item
        (obj "signatures" (vector (obj "label" (signature item) "documentation" (description item)))
             "activeSignature" 0)
        :null)))

(defun document-symbols (doc)
  (map 'vector (lambda (item)
                 (obj "name" (entry-name item) "detail" (signature item)
                      "kind" (case (entry-kind item) (6 13) (21 14) (7 5) (t 12))
                      "range" (entry-range item) "selectionRange" (entry-range item)))
       (remove-if-not #'entry-primary (reverse (document-definitions doc)))))

(load (merge-pathnames "bootstrap.lisp" *load-truename*))

;; No scheduler or native UI is needed by this image.
(ensure-directories-exist "var/lsp-runtime")
(with-open-file (out "var/lsp-runtime" :direction :output
                                          :if-exists :supersede :if-does-not-exist :create)
  (write-line (namestring (truename sb-ext:*runtime-pathname*)) out)
  (dolist (name '(:shasht :trivial-do :closer-mop))
    (write-line (namestring (asdf:system-source-directory name)) out)))
(weft-lsp::library "cl")
(asdf:clear-source-registry)
(asdf:clear-output-translations)
(sb-ext:save-lisp-and-die "var/weft-lsp.core" :toplevel #'weft-lsp:main
                          :compression #+sb-core-compression 5 #-sb-core-compression nil)

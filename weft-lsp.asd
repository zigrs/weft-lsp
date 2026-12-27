(asdf:defsystem "weft-lsp"
  :description "Standalone Common Lisp and Weft completion server over stdio"
  :version "0.3.0"
  :depends-on ("shasht" "sb-introspect" "sb-posix")
  :serial t
  :components ((:file "syntax") (:file "symbols") (:file "protocol")))

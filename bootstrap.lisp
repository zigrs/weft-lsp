(require :asdf)
(let* ((here (uiop:pathname-directory-pathname *load-truename*))
       (home (user-homedir-pathname))
       (*standard-output* *error-output*))
  (asdf:initialize-source-registry
   `(:source-registry
     ,@(loop for name in '("quicklisp/dists/quicklisp/software/" ".quicklisp/dists/quicklisp/software/")
             for dir = (merge-pathnames name home) when (probe-file dir) collect `(:tree ,dir))
     :inherit-configuration))
  (asdf:load-asd (merge-pathnames "weft-lsp.asd" here))
  (asdf:load-system :weft-lsp))

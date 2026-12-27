;;; weft-lsp.el --- Common Lisp completion with Eglot -*- lexical-binding: t; -*-
;; Package-Requires: ((emacs "29.1"))
;;; Commentary:
;; Load this file and run M-x weft-lsp from a Common Lisp buffer.
;; For automatic startup, call (weft-lsp-setup) and add eglot-ensure to
;; lisp-mode-hook.  Loading alone changes neither hooks nor server choices.
;;; Code:

(require 'eglot)
(require 'project)

(defgroup weft-lsp nil "Weft Common Lisp language server." :group 'eglot)
(defcustom weft-lsp-program nil
  "Override the weft-lsp executable.  Nil finds it beside this file or on PATH."
  :type '(choice (const nil) file))
(defcustom weft-lsp-index-project nil
  "When non-nil, also index Lisp files in the local project on launch.
Without this option all open buffers in the Eglot session are indexed."
  :type 'boolean)

(defconst weft-lsp--directory
  (file-name-directory (or load-file-name buffer-file-name default-directory)))

(defun weft-lsp--project-dir ()
  "Return a safe local project directory for `--project', or nil."
  (when weft-lsp-index-project
    (let* ((project (project-current nil))
           (root (or (and project (project-root project))
                     (locate-dominating-file
                      default-directory
                      (lambda (d) (ignore-errors (directory-files d nil "\\.asd\\'" t))))))
           (local (and root (file-local-name (expand-file-name root)))))
      (when (and local
                 (not (member (directory-file-name local) '("" "/")))
                 (not (file-equal-p local (file-local-name (expand-file-name "~")))))
        local))))

(defun weft-lsp--command (&rest _)
  "Return an argv list without going through a shell."
  (let* ((near (expand-file-name "weft-lsp" weft-lsp--directory))
         (remote (file-remote-p default-directory))
         (exe (or weft-lsp-program (and (not remote) (getenv "WEFT_LSP"))
                  (and (not remote) (file-executable-p near) near)
                  (and remote "weft-lsp")
                  (executable-find "weft-lsp")
                  (user-error "Set weft-lsp-program to the weft-lsp executable")))
         (dir (weft-lsp--project-dir)))
    (if dir (list exe "--project" dir) (list exe))))

;;;###autoload
(defun weft-lsp-setup ()
  "Register Weft Lisp for Eglot's Common Lisp buffers."
  (interactive)
  (add-to-list 'eglot-server-programs '((lisp-mode common-lisp-mode) . weft-lsp--command)))

;;;###autoload
(defun weft-lsp ()
  "Start Weft Lisp in the current Common Lisp project."
  (interactive)
  (unless (derived-mode-p 'lisp-mode) (user-error "Open a Common Lisp buffer first"))
  (let ((eglot-server-programs
         (cons '((lisp-mode common-lisp-mode) . weft-lsp--command) eglot-server-programs)))
    (call-interactively #'eglot)))

(provide 'weft-lsp)
;;; weft-lsp.el ends here

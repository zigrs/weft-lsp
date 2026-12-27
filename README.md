# Weft Lisp (`weft-lsp`)

独立的 Common Lisp 语言服务（v0.3.0）。用标准输入输出传输 LSP 消息，每个编辑器或项目启动自己的进程。完全本地静态分析运行，不需要启动 REPL / SLY 驻留镜像，也不依赖 Weft App、调度器、模型、API 密钥或网络。

## 构建与安装

依赖本机 SBCL（含 ASDF / `sb-introspect`）和本地可发现的 `shasht`（例如 `~/quicklisp`）。

```sh
./bin/build                        # 生成预热映像 lib/weft-lsp.core（约 12ms 冷启动）
ln -sf "$PWD/weft-lsp" ~/.local/bin/weft-lsp
./bin/check                        # 运行协议测试与无头 Emacs Eglot 测试
./bin/package-mac                  # 打包独立 macOS arm64 发行包到 var/
```

`weft-lsp` 启动脚本会自动解析符号链接：若存在 `lib/weft-lsp.core`，直接通过预编译映像启动（优先随包 `bin/sbcl`，否则回退系统 `sbcl`）；若未构建映像，则直接从源码运行 `main.lisp`。

## Emacs 接入

### 1. 直接注册到 Eglot（推荐）

将 `weft-lsp` 放入 `PATH`（如 `~/.local/bin/weft-lsp`）后，可直接注册到 `eglot-server-programs`：

```elisp
(add-to-list 'auto-mode-alist '("\\.asd\\'" . lisp-mode))

(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs
               '((lisp-mode common-lisp-mode) . ("weft-lsp" "--project" "."))))
```

或使用仓库自带的 `weft-lsp.el`（自动定位项目根目录或 `.asd` 所在目录，并在 TRAMP 远端回退远端 `weft-lsp`）：

```elisp
(require 'weft-lsp)
(setq weft-lsp-index-project t)
(weft-lsp-setup)
(add-hook 'lisp-mode-hook #'eglot-ensure)
```

也可以单次试用而不改动任何 hook：

```sh
emacs -Q -nw -l ./weft-lsp.el demo.lisp -f weft-lsp
```

打开 `.lisp` 或 `.asd` 文件后：
- 输入 `(cl:map-int` 触发补全为 `(cl:map-into`；支持大写保留（如 `(CL:MAP` → `(CL:MAPCAR`）
- `M-.` 跨文件跳转到项目定义，`M-,` 返回
- 函数签名与文档说明通过 `signatureHelp` / `hover`（ElDoc 或 `eglot-portal`）实时展示
- `imenu` / `consult-imenu` 通过 `documentSymbol` 浏览当前文件顶层定义

## 语言与生态特性

- **协议能力**：LSP / JSON-RPC 2.0，`Content-Length` 按 UTF-8 字节计数，位置采用 UTF-16 编码；支持全量与增量同步（`didOpen` / `didChange` / `didSave` / `didClose`）、`completion`（`:` 触发）、`hover`、`signatureHelp`（空格与 `(` 触发）、`definition`、`documentSymbol`。
- **包系统**：识别 `defpackage` / `cl:defpackage` / `uiop:define-package` 与 `in-package` / `cl:in-package`；支持 `:export`、`:use`、`:nicknames`、包级 `:local-nicknames`、`:import-from` / `:shadowing-import-from`，区分 `pkg:external` 与 `pkg::internal` 可见性。
- **词法作用域与结构**：静态分析半写完的未闭合 S-expression，跳过注释、字符串与 `#.` 读取期求值（绝不执行用户代码）；识别 `defun`、`defmacro`、`defgeneric`、`defmethod`、`defstruct`（含 `(defstruct (name ...))`）、`defclass`、`define-condition`、`let` / `let*`、`flet` / `labels` / `macrolet`、`lambda`、`destructuring-bind`、`multiple-value-bind`，以及 `loop` 的解构绑定、`and` 并行绑定、`with` 与 `into` 累加变量。
- **`cl-xev` 与 Protobuf / gRPC 支持**：内置识别 `defasync`、`async-lambda`、`with-runtime`、`with-task-group`、`with-open-socket`、`with-async-file` 等异步宏的形式参数与关键字参数；对 `protoc-gen-clxev` 生成的 `.pb.lisp`（`define-enum`、`define-message`、`define-service`）静态推导结构体构造器、谓词、编解码函数、字段访问器、`has-*-p` / `clear-*` / `*-case` 以及 gRPC 客户端 stub 签名与跨文件跳转。
- **项目索引**：`--project DIR` 启动时扫描项目下 `.lisp`、`.cl`、`.lsp`、`.asd` 文件（上限 256 个文件、单文件 256 KiB、总预算 4 MiB，自动跳过隐藏目录与 `var` / `build` / `target` / `zig-out` / `_build` / `deps` 等构建产物），并在新文件 `didSave` 时自动纳入项目索引，关闭缓冲区后仍可跨文件补全与跳转。

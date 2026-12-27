"""A local stdio LSP client. Does not start a daemon, editor or agent."""
import json
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

exe = Path(sys.argv[1] if len(sys.argv) > 1 else "weft-lsp").resolve()
uri = "file:///memory.lisp"
identifier = {"uri": uri}
serial = 0


def send(method, params, notify=False):
    global serial
    msg = dict(jsonrpc="2.0", method=method, params=params)
    if not notify:
        serial += 1
        msg["id"] = serial
    body = json.dumps(msg, ensure_ascii=False).encode()
    proc.stdin.write(f"Content-Length: {len(body)}\r\nContent-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n".encode() + body)
    proc.stdin.flush()
    if notify:
        return
    header = proc.stdout.readline()
    assert header.startswith(b"Content-Length: "), header
    assert proc.stdout.readline() == b"\r\n"
    data = json.loads(proc.stdout.read(int(header.split(b":")[1])))
    assert data["id"] == serial and data["jsonrpc"] == "2.0", data
    return data


def request(name, params):
    return send("textDocument/" + name, params)["result"]


def change(text, version):
    send("textDocument/didChange", dict(textDocument=dict(identifier, version=version),
                                        contentChanges=[dict(text=text)]), True)


def at(text):
    return dict(textDocument=identifier, position={
        "line": text.count("\n"),
        "character": len(text.rsplit("\n", 1)[-1].encode("utf-16-le")) // 2})


def complete(text):
    result = request("completion", at(text))
    return {item["label"]: item for item in result["items"]} if result else {}


with tempfile.TemporaryDirectory(prefix="Weft 补全 ") as directory:
    root = Path(directory).resolve()
    sibling = root / "助手.lisp"
    proto = root / "hello.pb.lisp"
    sentry = root / "should-not-exist"
    sibling.write_text(f'''(defpackage #:tools (:nicknames #:tl) (:use #:cl) (:export #:reference-plan))
(in-package #:tools)
(defun reference-plan (brief &optional context) "工程文档" brief)
(defun private-note () 17)
(xev:defasync fetch-stream (endpoint &key timeout-ms) "异步拉取" endpoint)
#.(with-open-file (s "{sentry}" :direction :output) (write-line "oops" s))
''', encoding="utf-8")
    proto.write_text('''(xev-proto:ensure-package "XEV.PB.DEMO.V1")
(cl:in-package #:xev.pb.demo.v1)
(xev-proto:define-message hello-request
  (1 user-name :string)
  (2 dry-run :bool :optional))
(xev-grpc-proto:define-service greeter
  (say-hello "/demo.v1.Greeter/SayHello" hello-request hello-request))
''', encoding="utf-8")
    with subprocess.Popen([exe, "--project", root], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, cwd=root) as proc:
        try:
            result = send("initialize", {"capabilities": {}})["result"]
            assert result["capabilities"]["textDocumentSync"]["change"] == 2
            send("initialized", {}, True)
            code = "(in-package #:weft)\n(deflow my-flow (:title \"试跑\") (task)\n  (paral"
            send("textDocument/didOpen", dict(textDocument=dict(identifier, languageId="lisp",
                                                                 version=1, text=code)), True)
            assert "parallel" in complete(code)
            point = dict(line=2, character=3)
            send("textDocument/didChange", dict(textDocument=dict(identifier, version=2),
                contentChanges=[dict(range=dict(start=point, end=at(code)["position"]), text='print "中文🧶" tas')]), True)
            code = code[:-5] + 'print "中文🧶" tas'
            answer = complete(code)["task"]["textEdit"]
            assert answer["range"]["start"]["character"] == at(code[:-3])["position"]["character"]
            assert answer["newText"] == "task"
            # Ignore stale changes and recover from a bad request.
            change("old", 1)
            assert complete(code)["task"]
            assert send("unsupported", {})["error"]["code"] == -32601
            samples = [
                ("(mapca", {"mapcar", "mapcan"}, set()),
                ("(tools:ref", {"tools:reference-plan"}, set()),
                ("(tl:ref", {"tl:reference-plan"}, set()),
                ("(tools:pri", set(), {"tools:private-note"}),
                ("(tools::pri", {"tools::private-note"}, set()),
                ("(tools::fe", {"tools::fetch-stream"}, set()),
                ("(defpackage #:app (:use #:cl) (:import-from #:tools #:private-note)\n"
                 "  (:local-nicknames (#:pb #:xev.pb.demo.v1)))\n"
                 "(in-package #:app)\n(private-no", {"private-note"}, set()),
                ("(defpackage #:app (:use #:cl) (:local-nicknames (#:pb #:xev.pb.demo.v1)))\n"
                 "(in-package #:app)\n(pb:make-hello-", {"pb:make-hello-request"}, set()),
                ("(defpackage #:app (:use #:cl) (:local-nicknames (#:pb #:xev.pb.demo.v1)))\n"
                 "(in-package #:app)\n(pb:hello-request-has-", {"pb:hello-request-has-dry-run-p"}, set()),
                ("(defpackage #:app (:use #:cl) (:local-nicknames (#:pb #:xev.pb.demo.v1)))\n"
                 "(in-package #:app)\n(pb:greeter-say-", {"pb:greeter-say-hello"}, set()),
                ("(xev:defasync run-job (socket-arg) (print socket-a", {"socket-arg"}, set()),
                ("(xev:async-lambda (chunk-bytes) (print chunk-b", {"chunk-bytes"}, set()),
                ("(xev:with-open-socket (peer-sock expr) (print peer-s", {"peer-sock"}, set()),
                ("(loop for (left-key right-val) on pairs and step-idx = 0 sum n into total-acc\n"
                 "      do (print left-k", {"left-key"}, set()),
                ("(loop for (left-key right-val) on pairs and step-idx = 0 sum n into total-acc\n"
                 "      do (print right-v", {"right-val"}, set()),
                ("(loop for (left-key right-val) on pairs and step-idx = 0 sum n into total-acc\n"
                 "      do (print total-a", {"total-acc"}, set()),
                ("(loop for (left-key right-val) on pairs and step-idx = 0 sum n into total-acc\n"
                 "      do (print step-i", {"step-idx"}, set()),
                ("(cl:MAP", {"cl:MAPCAR"}, set()),
                ("(CL:MAP", {"CL:MAPCAR"}, set()),
                ("(let* ((beta 3) (next be", {"beta"}, set()),
                ("(let ((beta 3) (next be", set(), {"beta"}),
                ("(defun sample (name) (print nam", {"name"}, set()),
                ("(flet ((maker (param) (print par", {"param"}, set()),
                ("(loop with plan = 1 do (print pla", {"plan"}, set()),
                ("(in-package #:weft)\n(work :planner \"稿\" x :sess", {":session"}, set()),
                ("(in-package #:weft)\n(job :a \"写\" x :edi", {":edits"}, set()),
                ("(in-package #:weft)\n(work :a \"写\" x :art", {":artifact"}, set()),
                ("(in-package #:weft)\n(shel", {"shell"}, set()),
                ("(in-package #:weft)\n(shell \"测\" argv :ti", {":timeout"}, set()),
                ("(in-package #:weft)\n(shell \"测\" argv :ch", {":check"}, set()),
                ("(in-package #:weft)\n(work :coder \"写\" x :boo", {":boost"}, set()),
                ("(in-package #:weft)\n(work :reviewer \"审\" x :sch", {":schema"}, set()),
                ("(in-package #:weft)\n(parse-j", {"parse-json"}, set()),
                ("(in-package #:weft)\n(json-f", {"json-field"}, set()),
                ("(in-package #:weft)\n(para", {"parallel", "param"}, set()),
                ("(in-package #:weft)\n(deflow r (:par", {":params"}, set()),
                ("(weft:arti", {"weft:artifact"}, set()),
                ("(in-package #:weft)\n(decide (\"A\" task) (revise \"B\" (note) (print not", {"note"}, set()),
                ("(in-package #:weft)\n(deflow r (:ver", {":version"}, set()),
                ("; text ma", set(), {"mapcar"}),
                ("#| #| deep |# ma", set(), {"mapcar"}),
                ('(print "ma', set(), {"mapcar"}),
                ("'(defun not-a-function (x) x)\n(not-a-f", set(), {"not-a-function"}),
                ("(in-package #:cl-user)\n(weft:dec", {"weft:decide"}, set()),
            ]
            for version, (code, expected, absent) in enumerate(samples, 3):
                change(code, version)
                actual = complete(code)
                assert expected <= actual.keys() and not absent & actual.keys(), (code, actual.keys())
            code = "(tools:reference-plan"
            change(code, 50)
            assert "工程文档" in request("hover", at(code))["contents"]["value"]
            assert request("definition", at(code))["uri"] == sibling.as_uri()
            change(code + " ", 51)
            assert "brief" in request("signatureHelp", at(code+" "))["signatures"][0]["label"]
            code = "(defun local-assist () 1)\n(local-ass"
            change(code, 52)
            assert complete(code)["local-assist"]
            assert request("documentSymbol", {"textDocument": identifier})[0]["name"] == "local-assist"
            code += "ist"
            change(code, 53)
            assert request("definition", at(code))["range"]["start"] == dict(line=0, character=7)
            # Newly created project file survives didSave -> didClose for cross-file queries.
            created = root / "新模块.lisp"
            created_text = "(in-package #:tools)\n(defun fresh-saved-fn (item) item)\n"
            created.write_text(created_text, encoding="utf-8")
            created_uri = created.as_uri()
            send("textDocument/didOpen", dict(textDocument=dict(uri=created_uri, languageId="lisp",
                                                                 version=1, text=created_text)), True)
            send("textDocument/didSave", dict(textDocument=dict(uri=created_uri)), True)
            send("textDocument/didClose", dict(textDocument=dict(uri=created_uri)), True)
            change("(tools::fresh-sav", 60)
            assert "tools::fresh-saved-fn" in complete("(tools::fresh-sav")
            change("(tools::fresh-saved-fn", 61)
            assert request("definition", at("(tools::fresh-saved-fn"))["uri"] == created_uri
            change(code, 62)
            assert not sentry.exists()
            elapsed = []
            for _ in range(100):
                start = time.perf_counter_ns()
                assert "local-assist" in complete(code)
                elapsed.append((time.perf_counter_ns() - start) / 1e6)
            print(f"ok · Lisp LSP {len(samples)} cases, navigation, UTF-16, 100 warm stdio completions "
                  f"p50 {statistics.median(elapsed):.2f}ms p95 {sorted(elapsed)[94]:.2f}ms")
            send("textDocument/didClose", {"textDocument": identifier}, True)
            assert complete(code) == {}
            assert send("shutdown", {})["result"] is None
            send("exit", {}, True)
            assert proc.wait(timeout=4) == 0
        finally:
            if proc.poll() is None:
                proc.kill()

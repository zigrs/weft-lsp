"""Bundle SBCL, lib/weft-lsp.core, and relocated Mach-O libraries into a standalone folder."""
from pathlib import Path
import re
import shutil
import subprocess
import sys

contents = Path(sys.argv[1]).resolve()
libs = contents / "Frameworks"
notices = contents / "Licenses"
sbcl, json_lib, trivial_do, mop = map(Path, Path("var/lsp-runtime").read_text().splitlines())
installed = {}
minimum = (14, 0)


def copy(src, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)
    return dest


def native(src, dest):
    global minimum
    source = src.resolve()
    if dest in installed:
        if installed[dest] != source:
            raise RuntimeError(f"Conflicting libraries named {dest.name}")
        return
    installed[dest] = source
    copy(source, dest).chmod(0o755)
    info = subprocess.check_output(["otool", "-l", source], text=True)
    version = re.search(r"\bminos ([\d.]+)", info)
    if version:
        minimum = max(minimum, tuple(map(int, version[1].split("."))))
    imports = subprocess.check_output(["otool", "-L", source], text=True)
    changes = []
    for line in imports.splitlines()[1:]:
        path = line.strip().split(" (compatibility")[0]
        if path.startswith(("/usr/lib/", "/System/", "@rpath/", "@loader_path/")):
            continue
        dep = Path(path)
        if dep.resolve() == source:
            continue
        native(dep, libs / dep.name)
        changes.extend(["-change", path, "@executable_path/../Frameworks/" + dep.name])
    if dest.suffix == ".dylib":
        changes.extend(["-id", "@rpath/" + dest.name])
    if changes:
        subprocess.run(["install_name_tool", *changes, dest], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", dest], check=True)


copy("var/weft-lsp.core", contents / "lib/weft-lsp.core")
copy("weft-lsp", contents / "weft-lsp").chmod(0o755)
copy("weft-lsp.el", contents / "weft-lsp.el")
copy("README.md", contents / "README.md")
for lib, name in [(trivial_do, "Trivial-Do"), (mop, "Closer-MOP"), (json_lib, "Shasht")]:
    for candidate in ("LICENSE.md", "LICENSE", "LICENSE.txt", "COPYING"):
        if (lib / candidate).is_file():
            copy(lib / candidate, notices / (name + ".txt"))
            break
native(sbcl, contents / "bin/sbcl")
for src, dest in [("COPYING", "SBCL"), ("CREDITS", "SBCL-credits")]:
    if (sbcl.parents[2] / "share/doc/sbcl" / src).is_file():
        copy(sbcl.parents[2] / "share/doc/sbcl" / src, notices / (dest + ".txt"))
for lib in installed.values():
    if lib.name.startswith("libzstd"):
        for candidate in ("LICENSE", "LICENSE.txt", "COPYING"):
            if (lib.parents[1] / candidate).is_file():
                copy(lib.parents[1] / candidate, notices / "Zstd.txt")
                break
print("Weft Lisp · macOS " + ".".join(map(str, minimum)) + "+")

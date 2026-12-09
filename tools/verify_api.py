#!/usr/bin/env python3
"""Checks every WoW client name the addon uses against Blizzard's own Forever UI source.

    python3 tools/verify_api.py PATH_TO_WOW_UI_SOURCE        writes tests/verified_api.lua

PATH is a checkout of the `forever` branch of github.com/Gethe/wow-ui-source:

    git clone --depth 1 --branch forever https://github.com/Gethe/wow-ui-source.git

The list of names comes from tests/api_scan.lua (the same scanner the test uses). Each name
must be found in the source, as a definition (best) or, failing that, as something Blizzard's
own code uses. Anything not found is listed and the run fails, so a misspelled or removed
API cannot reach a release.

What this proves: the name exists somewhere in Blizzard's Forever UI source. That is a typo and
removal check, not a proof that the object we call a method on has it, nor that arguments and
return values are right (those were read against the API documentation by hand). Known limits:
- a method name is matched anywhere in Blizzard's code (":Add(" on a Settings container is "found"
  through an unrelated mixin);
- names the addon also defines itself are skipped by the scanner (except those in ALWAYS_CHECK
  in tests/api_scan.lua);
- a global's fallback match can be a comment or glue-screen code;
- parent keys (frame.Inset, scroll.EditBox) and third-level members (Settings.VarType.String)
  are not checked; they were verified by hand.

Requires: lupa (pip install lupa), ripgrep (rg).
"""
import os
import re
import subprocess
import sys

from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)


def scan_addon():
    lua = lua51.LuaRuntime()
    used = lua.eval('dofile("tests/api_scan.lua").scan("CompletionistQ.toc")')
    return {kind: sorted(str(k) for k in used[kind].keys())
            for kind in ("globals", "members", "methods", "events", "templates")}


class Source:
    def __init__(self, path):
        self.addons = os.path.join(path, "Interface", "AddOns")
        if not os.path.isdir(self.addons):
            sys.exit(f"{path} does not look like wow-ui-source (no Interface/AddOns)")
        version_file = os.path.join(path, "version.txt")
        self.version = open(version_file).read().strip() if os.path.exists(version_file) else "unknown"
        self.docs = os.path.join(self.addons, "Blizzard_APIDocumentationGenerated")

    def rg(self, pattern, *, docs_only=False):
        """First match as 'relative/path:line', or None."""
        target = self.docs if docs_only else self.addons
        cmd = ["rg", "-P", "-n", "-m1", "--sort", "path", "--no-heading", "-g", "*.lua", "-g", "*.xml", "-e", pattern, target]
        out = subprocess.run(cmd, capture_output=True, text=True).stdout.splitlines()
        if not out:
            return None
        path, line = out[0].split(":")[0:2]
        return f"{os.path.relpath(path, self.addons)}:{line}"

    def doc_member(self, namespace, name):
        """A documented C_ function: a doc file that declares the namespace and the name."""
        cmd = ["rg", "-l", "-F", f'Namespace = "{namespace}"', self.docs]
        for path in subprocess.run(cmd, capture_output=True, text=True).stdout.splitlines():
            for number, line in enumerate(open(path, encoding="utf-8"), 1):
                if f'Name = "{name}"' in line:
                    return f"{os.path.relpath(path, self.addons)}:{number}"
        return None


def verify(src, used):
    found = {kind: {} for kind in used}
    missing = []

    def record(kind, name, where):
        if where:
            found[kind][name] = where
        else:
            missing.append(f"{kind}: {name}")

    for name in used["globals"]:
        e = re.escape(name)
        where = (src.rg(rf"(?:^|\s)function\s+{e}\s*\(")
                 or src.rg(rf"^\s*{e}\s*=[^=]")
                 or src.rg(rf'name="{e}"')
                 or src.rg(rf'Name = "{e}"')
                 or src.rg(rf"(?<![\w.:]){e}\b"))
        record("globals", name, where)

    for name in used["members"]:
        ns, member = name.rsplit(".", 1)
        e_ns, e_member = re.escape(ns), re.escape(member)
        where = None
        if ns.startswith("C_"):
            where = src.doc_member(ns, member)
        where = (where
                 or src.rg(rf"function\s+{e_ns}\.{e_member}\s*\(")
                 or src.rg(rf"{e_ns}\.{e_member}\s*=[^=]")
                 or src.rg(rf"(?<![\w.:]){e_ns}\.{e_member}\b"))
        record("members", name, where)

    for name in used["methods"]:
        e = re.escape(name)
        where = (src.rg(rf":{e}\s*\(")
                 or src.rg(rf"function\s+[\w.]+[:.]{e}\s*\(")
                 or src.rg(rf"\b{e}\s*=\s*function"))
        record("methods", name, where)

    for name in used["events"]:
        record("events", name, src.rg(rf'LiteralName = "{re.escape(name)}"', docs_only=True))

    for name in used["templates"]:
        e = re.escape(name)
        where = src.rg(rf'name="{e}"') or src.rg(rf"(?<![\w.:]){e}\b")
        record("templates", name, where)
    return found, missing


def write_manifest(src, found):
    out = [
        "-- GENERATED by tools/verify_api.py. Do not edit by hand.",
        "--",
        "-- Every client name the addon uses, with where it was found in Blizzard's own UI",
        f"-- source ({src.version}, github.com/Gethe/wow-ui-source, branch forever).",
        "-- tests/test_api_manifest.lua fails if the addon uses a name that is not listed here.",
        "",
        "return {",
        f'    source = "wow-ui-source forever {src.version}",',
    ]
    for kind in ("globals", "members", "methods", "events", "templates"):
        out.append(f"    {kind} = {{")
        for name in sorted(found[kind]):
            out.append(f'        ["{name}"] = "{found[kind][name]}",')
        out.append("    },")
    out.append("}")
    with open("tests/verified_api.lua", "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src = Source(sys.argv[1])
    used = scan_addon()
    found, missing = verify(src, used)
    total = sum(len(v) for v in used.values())
    if missing:
        print(f"NOT FOUND in {src.version} ({len(missing)} of {total}):", file=sys.stderr)
        for item in missing:
            print("  " + item, file=sys.stderr)
        sys.exit(1)
    write_manifest(src, found)
    print(f"verified {total} names against {src.version}; wrote tests/verified_api.lua")


if __name__ == "__main__":
    main()

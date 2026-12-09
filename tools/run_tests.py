#!/usr/bin/env python3
"""Runs tests/run.lua on Lua 5.1 via lupa when no lua5.1 binary is installed.

    pip install lupa && python3 tools/run_tests.py
"""
import os
import sys

from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

lua = lua51.LuaRuntime()
# lupa has no io.popen: hand the TOC test the addon's .lua files on disk.
addon_files = []
for folder, dirs, files in os.walk("."):
    # Same rule as tests/test_toc.lua: skip hidden folders (.git, CI's .lua install) and dev folders.
    dirs[:] = [d for d in dirs if not d.startswith(".") and d not in ("tests", "tools", "node_modules")]
    addon_files += [os.path.relpath(os.path.join(folder, f), ".").replace(os.sep, "/") for f in files if f.endswith(".lua")]
lua.globals().ADDON_LUA_FILES = lua.table_from(sorted(addon_files))
# os.exit inside lupa would kill the interpreter without a useful status; capture it instead.
lua.execute("os.exit = function(code) error('__exit__' .. tostring(code or 0)) end")
try:
    with open("tests/run.lua", encoding="utf-8") as f:
        lua.execute(f.read())
except lua51.LuaError as err:
    if "__exit__1" in str(err):
        sys.exit(1)
    raise

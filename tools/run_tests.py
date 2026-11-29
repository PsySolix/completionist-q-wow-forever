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
# os.exit inside lupa would kill the interpreter without a useful status; capture it instead.
lua.execute("os.exit = function(code) error('__exit__' .. tostring(code or 0)) end")
try:
    with open("tests/run.lua", encoding="utf-8") as f:
        lua.execute(f.read())
except lua51.LuaError as err:
    if "__exit__1" in str(err):
        sys.exit(1)
    raise

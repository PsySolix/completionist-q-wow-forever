#!/usr/bin/env python3
"""Runs capture.lua on Lua 5.1 via lupa (pip install lupa) when lua5.1 is not installed."""
import os
from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.chdir(ROOT)
lua = lua51.LuaRuntime()
with open("tools/screenshots/capture.lua", encoding="utf-8") as f:
    lua.execute(f.read())

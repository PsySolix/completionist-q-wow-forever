#!/usr/bin/env python3
"""Generates Data/TurnIns.lua, the fallback turn-in table.

Input is a JSON file in a neutral intermediate format, so the extraction step
(QuestieDB today, maybe wago.tools tables later) stays separate from the Lua
output:

    {
      "source": "QuestieDB <commit or version>",
      "licence": "GPL-3.0",
      "quests": {
        "<questID>": { "finisher": <npcID or -objectID or 0>, "uiMapID": <int>, "x": <0-100>, "y": <0-100> },
        ...
      }
    }

Usage:
    python3 tools/build_turnins.py turnins.json            # writes Data/TurnIns.lua
    python3 tools/build_turnins.py turnins.json -o out.lua

TODO (next step): tools/extract_questie.py producing the JSON above from
QuestieDB. A quest's finishedBy is {{npcIDs},{objectIDs}}; an NPC's spawns are
keyed by AreaTable zone IDs, which Questie's ZoneDB maps to uiMapIDs. Pick the
spawn in the zone with the most spawns. Prefer Forever data where Questie has it.
"""
import argparse
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

HEADER = """-- GENERATED FILE - do not edit by hand. Regenerate with tools/build_turnins.py.
--
-- Source:  {source}
-- Licence: {licence}
--
-- Format: [questID] = {{ finisherID, uiMapID, x, y }}
--   finisherID  > 0 NPC id, < 0 object id, 0 unknown
--   x, y        0-100 map percent on uiMapID (same as /way)

local _, ns = ...

ns.TurnInData = {{
"""


def lua_comment_safe(text):
    return str(text).replace("\n", " ").replace("\r", " ")


def validate(qid, row):
    finisher, map_id, x, y = int(row.get("finisher", 0)), int(row["uiMapID"]), float(row["x"]), float(row["y"])
    if map_id <= 0:
        raise ValueError(f"quest {qid}: uiMapID must be positive")
    if not (0 <= x <= 100 and 0 <= y <= 100):
        raise ValueError(f"quest {qid}: x/y must be 0-100 map percent")
    return finisher, map_id, x, y


def render(data):
    quests = data.get("quests", {})
    out = [HEADER.format(source=lua_comment_safe(data.get("source", "unknown")),
                         licence=lua_comment_safe(data.get("licence", "unknown")))]
    for qid in sorted(quests, key=int):
        finisher, map_id, x, y = validate(qid, quests[qid])
        out.append(f"    [{int(qid)}] = {{ {finisher}, {map_id}, {x:.2f}, {y:.2f} }},\n")
    out.append("}\n")
    return "".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("input", help="intermediate JSON file")
    ap.add_argument("-o", "--output", default=os.path.join(ROOT, "Data", "TurnIns.lua"))
    args = ap.parse_args()
    with open(args.input, encoding="utf-8") as f:
        data = json.load(f)
    text = render(data)
    with open(args.output, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"wrote {len(data.get('quests', {}))} quests to {args.output}", file=sys.stderr)


if __name__ == "__main__":
    main()

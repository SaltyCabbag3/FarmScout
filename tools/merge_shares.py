"""Merges FarmScout logs from several players into CommunityData.lua (the shared layer that
ships with the addon).

    python tools/merge_shares.py FILE [FILE ...]

Each FILE can be:
  - a FarmScout SavedVariables file (WTF/Account/<account>/SavedVariables/FarmScout.lua):
    its owner's own log, and every share they imported;
  - a text file of share strings ("FS1|..." lines, as /fs share exports them);
  - another CommunityData.lua.
The current CommunityData.lua is always read first, so merging adds to it. One share per
contributor is kept: the newest. Send the resulting CommunityData.lua to the others (it goes
in the FarmScout folder), or its lines as text for /fs share -> Import.
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ADDON = HERE.parent
OUT = ADDON / "CommunityData.lua"
sys.path.insert(0, str(ADDON.parent / "ProfScan" / "tools"))
import luadata  # ProfScan's Lua table reader  # noqa: E402

SHARE = re.compile(r"FS1\|([0-9a-z]+)\|(\d+)\|[^\"\r\n]*")


def clean(s):
    return re.sub(r"[|~;,:]", " ", str(s or ""))


def encode(contributor, at, mobs, objects=None):
    """The share string for a log table (same format as Share.lua): mobs, then nodes and chests."""
    parts = []
    for npc, m in luadata.as_dict(mobs).items():
        m = luadata.as_dict(m)
        looted, gathered = int(m.get("looted") or 0), int(m.get("gathered") or 0)
        if not looted and not gathered:
            continue
        hits = luadata.as_dict(m.get("hits"))
        items = ",".join("%d:%d:%d" % (int(i), int(q), int(hits.get(i, min(int(q), looted or int(q)))))
                         for i, q in luadata.as_dict(m.get("items")).items())
        gather = ",".join("%d:%d" % (int(i), int(q)) for i, q in luadata.as_dict(m.get("gather")).items())
        parts.append("%d,%d,%d,%d,%d,%s,%s;%s;%s" % (int(npc), looted, int(m.get("money") or 0), gathered,
                                                     int(m.get("level") or 0), clean(m.get("zone")),
                                                     clean(m.get("name")), items, gather))
    for oid, o in luadata.as_dict(objects).items():
        o = luadata.as_dict(o)
        opened = int(o.get("opened") or 0)
        if not opened:
            continue
        hits = luadata.as_dict(o.get("hits"))
        items = ",".join("%d:%d:%d" % (int(i), int(q), int(hits.get(i, min(int(q), opened))))
                         for i, q in luadata.as_dict(o.get("items")).items())
        parts.append("o%d,%d,%d,%s,%s,%s;%s" % (int(oid), opened, int(o.get("money") or 0), clean(o.get("kind")),
                                                clean(o.get("zone")), clean(o.get("name")), items))
    return "FS1|%s|%d|%s" % (contributor, int(at), "~".join(parts))


def shares_from(path, text):
    """[(contributor, time, share string)] found in a file."""
    found = [(m.group(1), int(m.group(2)), m.group(0)) for m in SHARE.finditer(text)]
    if "FarmScoutDB" in text:
        db = luadata.load_assignments(text).get("FarmScoutDB") or {}
        db = luadata.as_dict(db)
        owner = db.get("contributor")
        if owner:
            found.append((owner, int(path.stat().st_mtime),
                          encode(owner, path.stat().st_mtime, db.get("mobs"), db.get("objects"))))
        for cid, log in luadata.as_dict(db.get("shared")).items():
            log = luadata.as_dict(log)
            found.append((cid, int(log.get("at") or 0), encode(cid, log.get("at") or 0, log.get("mobs"), log.get("objects"))))
    return found


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    best = {}
    for path in [OUT] + [Path(p) for p in sys.argv[1:]]:
        if not path.exists():
            continue
        for cid, at, share in shares_from(path, path.read_text(encoding="utf-8", errors="replace")):
            if cid not in best or at >= best[cid][0]:
                best[cid] = (at, share)
    lines = [
        "-- Shared FarmScout logs shipped with the addon: made by tools/merge_shares.py. Do not edit by hand.",
        "local _, ns = ...",
        "-- [contributor] = \"FS1|...\" share string (Share.lua)",
        "ns.COMMUNITY = {",
    ]
    for cid in sorted(best):
        lines.append('  ["%s"] = "%s",' % (cid, best[cid][1].replace("\\", "\\\\").replace('"', '\\"')))
    lines.append("}")
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    mobs = sum(best[c][1].count("~") + (1 if best[c][1].split("|", 3)[3] else 0) for c in best)
    print(f"wrote {OUT}: {len(best)} contributors, {mobs} mob logs")


if __name__ == "__main__":
    main()

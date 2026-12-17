#!/usr/bin/env python3
"""Turn backs at road stops, from the vehicles' MOVE_PATH (spec 4.5 [読],
11.37: the e2e E5's check). Read only: it reads JSON files, writes JSON.

Usage:
  python3 tools/turnback.py INPUT.json
  python3 tools/turnback.py --paths PATHS.json --veh H_veh_00.json ... \
      [--lanes LANES.json] [--streets STREETS.json] [--terminals n7,n8]

INPUT.json (or what --paths and --veh make):
  lines: [ { line (the game's line id), kind ("loop", "loop1", "p2p"),
             stops: [ { id (the plan's stop id or "hub"), street (the
             entity of the street the stop is on; null for the hub),
             kind ("stop" a road stop, "hub", "terminal") } ] } ]
  reads: [ { line, vehicle, stopIndex (TRANSPORT_VEHICLE.stopIndex: the
             stop it heads for, 0-based), path (MOVE_PATH.path.edges as
             "entity:lane", one entity's run kept as its first: the e2e's
             lua veh.lua) } ]
  laneDirs (optional): { entity: { lane: 1, -1 or 0 } } - the lane's
             direction, the spec's (ii): its TRANSPORT_NETWORK edge's
             conns[1] -> conns[2] against the street's BASE_EDGE node0 ->
             node1 (1: node0 -> node1, -1: node1 -> node0, 0: not told;
             TF3ナレッジ routing.md:15). docs/e2e.md has the eval that
             reads it. laneOffsets (the geometry's offset) is not taken:
             its sign is no direction (every right-hand lane read -2,
             routing.md:36); given, it is listed in "ignored"
  streets (optional): [ { id, node0, node1 } ] - a stop whose street has
             an end node where only that street meets is a dead end
  deadEnds (optional): [ street entity ] - told directly

A read of leg i (from stop i to stop i+1, 1-based) is one with
stopIndex == i mod n whose path has 2 or more entities, the first its
first stop's street and the last its next stop's (the hub's end not
checked). A leg of the line with no such read is BLOCKED.
Checked: the road stops only. Left out: the hub, bus terminals, an
out-and-back's ends (the line's first stop and a stop whose stop before
and after are one stop) and dead ends (spec 4.5 [読]).
A turn back at a stop is
  (i)  the entity just before the stop's street in a read of the leg in
       and the one just after it in a read of the leg out are one street
       on different lanes (TF3ナレッジ routing.md: 26838 lane 2 -> 28112
       -> stop -> 26838 lane 1); or
  (ii) the lanes of the stop's street in those reads run both ways
       (directions from laneDirs only; a lane not told is "unknown",
       never a turn back).
Reads of one vehicle are paired first; with none, any read of each leg.

Prints { turnbacks: [ { line, stop, id, street, why: ["i", "ii"],
before, after, lanes } ], turnbackN, blocked: [ { line, leg, from, to } ],
blockedN, checked: [ ... ], excluded: [ { line, stop, id, why } ],
unknownLanes: [ "entity:lane" ], ignored: [ "laneOffsets" ] (when given) }. The e2e passes with turnbackN 0 and
blockedN 0.
"""
import argparse
import json
import sys


def load(path):
    """A tf3ctl answer (a progress line may come before the JSON)."""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    start = text.find("{")
    if start < 0:
        raise ValueError(f"{path}: no JSON object")
    return json.loads(text[start:])


def parse(key):
    """'entity:lane' as (entity, lane); None when it does not read."""
    try:
        e, l = str(key).split(":")
        return int(e), int(l)
    except (ValueError, AttributeError):
        return None


def direction(tables, entity, lane):
    """1, -1 or None for a lane of entity: laneDirs only (the lane's conns
    against the street's node0 -> node1). An offset's sign is no
    direction (routing.md:36), so laneOffsets is never read here."""
    dirs = tables.get("laneDirs") or {}
    d = (dirs.get(str(entity)) or {}).get(str(lane))
    if d in (1, -1) and not isinstance(d, bool):
        return d
    return None


def dead_ends(data):
    out = set(int(x) for x in data.get("deadEnds") or [])
    streets = data.get("streets") or []
    meets = {}
    for s in streets:
        for n in (s.get("node0"), s.get("node1")):
            if n is not None:
                meets[n] = meets.get(n, 0) + 1
    for s in streets:
        if any(meets.get(n, 0) == 1 for n in (s.get("node0"), s.get("node1"))):
            out.add(int(s["id"]))
    return out


def excluded_why(line, j, dead):
    stops = line["stops"]
    n = len(stops)
    s = stops[j]
    kind = s.get("kind", "stop")
    if kind in ("hub", "terminal"):
        return kind
    if line.get("kind") == "p2p":
        if j == 0:
            return "end"
        if n > 2 and stops[(j - 1) % n].get("id") == stops[(j + 1) % n].get("id"):
            return "end"
    if s.get("street") is not None and int(s["street"]) in dead:
        return "deadEnd"
    return None


def leg_reads(line, reads):
    """{ leg (1-based): [ (vehicle, [(entity, lane)]) ] } of full reads."""
    stops = line["stops"]
    n = len(stops)
    out = {i: [] for i in range(1, n + 1)}
    for r in reads:
        if r.get("line") != line["line"] or not isinstance(r.get("stopIndex"), int):
            continue
        path = [p for p in (parse(x) for x in r.get("path") or []) if p]
        if len(path) < 2:
            continue
        nxt = r["stopIndex"] % n
        leg = nxt if nxt > 0 else n  # from stop leg (1-based) to stop leg+1
        a, b = stops[leg - 1], stops[nxt]
        if a.get("street") is not None and path[0][0] != int(a["street"]):
            continue
        if b.get("street") is not None and path[-1][0] != int(b["street"]):
            continue
        out[leg].append((r.get("vehicle"), path))
    return out


def check(data):
    tables = {"laneDirs": data.get("laneDirs")}
    dead = dead_ends(data)
    res = {"turnbacks": [], "blocked": [], "checked": [], "excluded": [], "unknownLanes": []}
    unknown = set()
    for line in data.get("lines") or []:
        stops = line["stops"]
        n = len(stops)
        reads = leg_reads(line, data.get("reads") or [])
        for leg in range(1, n + 1):
            if not reads[leg]:
                res["blocked"].append({"line": line["line"], "leg": leg, "from": stops[leg - 1].get("id"),
                                       "to": stops[leg % n].get("id")})
        for j in range(n):
            s = stops[j]
            why = excluded_why(line, j, dead)
            if why:
                res["excluded"].append({"line": line["line"], "stop": j, "id": s.get("id"), "why": why})
                continue
            street = int(s["street"])
            into = reads[j if j > 0 else n]  # leg ending at stop j
            out = reads[j + 1]  # leg leaving stop j
            if not into or not out:
                continue  # its legs are BLOCKED above
            same = [(a, b) for (va, a) in into for (vb, b) in out if va == vb and va is not None]
            pairs = same or [(a, b) for (_, a) in into for (_, b) in out]
            found = None
            for a, b in pairs:
                # (i) the street before the stop's and the one after it
                ia = len(a) - 1
                while ia >= 0 and a[ia][0] == street:
                    ia -= 1
                ib = 0
                while ib < len(b) and b[ib][0] == street:
                    ib += 1
                before = a[ia] if ia >= 0 else None
                after = b[ib] if ib < len(b) else None
                whys = []
                if before and after and before[0] == after[0] and before[1] != after[1]:
                    whys.append("i")
                # (ii) the stop street's lanes both ways
                lanes = [x for x in a[ia + 1:] + b[:ib] if x[0] == street]
                dirs = set()
                for e, l in lanes:
                    d = direction(tables, e, l)
                    if d is None:
                        unknown.add(f"{e}:{l}")
                    else:
                        dirs.add(d)
                if dirs == {1, -1}:
                    whys.append("ii")
                item = {"line": line["line"], "stop": j, "id": s.get("id"), "street": street, "why": whys,
                        "before": f"{before[0]}:{before[1]}" if before else None,
                        "after": f"{after[0]}:{after[1]}" if after else None,
                        "lanes": [f"{e}:{l}" for e, l in lanes]}
                if whys:
                    found = item
                    break
                found = found or item
            res["checked"].append({"line": line["line"], "stop": j, "id": s.get("id")})
            if found and found["why"]:
                res["turnbacks"].append(found)
    res["unknownLanes"] = sorted(unknown)
    if data.get("laneOffsets"):
        res["ignored"] = ["laneOffsets"]
    res["turnbackN"] = len(res["turnbacks"])
    res["blockedN"] = len(res["blocked"])
    return res


def from_paths(paths, veh_answers, terminals=()):
    """The input of BHP's paths answer and the e2e's vehicle reads: a
    line's stops from its legs (the hub "hub"; a stop's street the last
    edge of its leg in), terminals: the plan's stop ids that are bus
    terminals."""
    result = paths.get("result", paths)
    lines = []
    for g in result.get("groups") or []:
        for ln in g.get("lines") or []:
            legs = ln.get("legs") or []
            ids = ln.get("stops") or [lg.get("from") for lg in legs]
            stops = []
            for i, sid in enumerate(ids):
                into = legs[i - 1] if legs else {}
                edges = into.get("edges") or []
                if sid == "hub":
                    stops.append({"id": sid, "street": None, "kind": "hub"})
                else:
                    stops.append({"id": sid, "street": edges[-1] if edges else None,
                                  "kind": "terminal" if sid in terminals else "stop"})
            lines.append({"line": ln.get("line"), "kind": g.get("kind"), "stops": stops})
    reads = []
    for a in veh_answers:
        for r in (a.get("value") or a).get("veh") or []:
            if "path" in r:
                reads.append({"line": r.get("line"), "vehicle": r.get("vehicle"), "stopIndex": r.get("stopIndex"),
                              "path": r.get("path")})
    return {"lines": lines, "reads": reads}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("input", nargs="?")
    ap.add_argument("--paths")
    ap.add_argument("--veh", nargs="*", default=[])
    ap.add_argument("--lanes", help="JSON with laneDirs (or the eval's answer whose value has it)")
    ap.add_argument("--streets", help="JSON: a list of {id, node0, node1}, or {streets, deadEnds}")
    ap.add_argument("--terminals", default="", help="the plan's stop ids that are bus terminals, comma separated")
    a = ap.parse_args(argv)
    if a.input:
        data = load(a.input)
    elif a.paths:
        terms = set(x for x in a.terminals.split(",") if x)
        data = from_paths(load(a.paths), [load(v) for v in a.veh], terms)
    else:
        ap.error("give INPUT.json or --paths and --veh")
    if a.lanes:
        lanes = load(a.lanes)
        # (tf3ctl eval's answer: the table under value)
        if isinstance(lanes.get("value"), dict):
            lanes = lanes["value"]
        for k in ("laneDirs", "laneOffsets"):
            if k in lanes:
                data[k] = lanes[k]
    if a.streets:
        with open(a.streets, encoding="utf-8") as f:
            st = json.load(f)
        if isinstance(st, list):
            data["streets"] = st
        else:
            data["streets"] = st.get("streets") or []
            data["deadEnds"] = st.get("deadEnds") or []
    json.dump(check(data), sys.stdout, ensure_ascii=False, indent=1)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())

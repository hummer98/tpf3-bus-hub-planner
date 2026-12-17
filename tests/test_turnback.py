"""Tests for tools/turnback.py (spec 4.5 [読], 11.37: the turn back check
of the e2e E5): TMPDIR=<a scratch dir> python3 -m unittest discover -s tests
(test_paths_and_veh writes a temporary directory)"""
import contextlib
import copy
import io
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import turnback  # noqa: E402

FIXTURE = os.path.join(HERE, "fixtures", "rw1b_turnback.json")


def fixture():
    with open(FIXTURE, encoding="utf-8") as f:
        return json.load(f)


def by_stop(res, key):
    return {(t["line"], t["id"]): t for t in res[key]}


class Rw1bTest(unittest.TestCase):
    """rw1b's own values (E-20261210-bhp-rw1b, BUG.md BHP-75・76)."""

    def setUp(self):
        self.data = fixture()
        self.res = turnback.check(self.data)

    def test_n3_k1_turns_back_by_i(self):
        tb = by_stop(self.res, "turnbacks")
        k1 = tb[(29454, "n3")]
        self.assertEqual(k1["street"], 28112)
        self.assertEqual(k1["before"], "26838:2")
        self.assertEqual(k1["after"], "26838:1")
        self.assertEqual(k1["why"], ["i"], "k1 leaves on the lane it came in on: (ii) not told by its reads")

    def test_n3_k2_turns_back_by_ii(self):
        k2 = by_stop(self.res, "turnbacks")[(29430, "n3")]
        self.assertIn("ii", k2["why"])
        self.assertEqual(k2["lanes"], ["28112:4", "28112:2"])

    def test_only_n3(self):
        self.assertEqual(self.res["turnbackN"], 2)
        self.assertEqual(sorted(by_stop(self.res, "turnbacks")), [(29430, "n3"), (29454, "n3")])

    def test_stops_not_turning_back_are_checked_not_flagged(self):
        checked = {(c["line"], c["id"]) for c in self.res["checked"]}
        # n5 (29752, street 28454): in from 28953, out to 29167
        self.assertIn((29454, "n5"), checked)
        self.assertNotIn((29454, "n5"), by_stop(self.res, "turnbacks"))
        self.assertIn((29454, "n6"), checked)
        self.assertNotIn((29454, "n6"), by_stop(self.res, "turnbacks"))

    def test_the_hub_is_left_out(self):
        ex = by_stop(self.res, "excluded")
        self.assertEqual(ex[(29454, "hub")]["why"], "hub")
        self.assertEqual(ex[(29430, "hub")]["why"], "hub")
        self.assertNotIn((29454, "hub"), {(c["line"], c["id"]) for c in self.res["checked"]})

    def test_blocked_legs(self):
        # 29430's leg n1 -> n6 has no read in these seven files
        self.assertEqual(self.res["blockedN"], 1)
        self.assertEqual(self.res["blocked"], [{"line": 29430, "leg": 5, "from": "n1", "to": "n6"}])

    def test_no_turn_back_without_the_n3_reads(self):
        data = copy.deepcopy(self.data)
        data["reads"] = [r for r in data["reads"] if not (r["path"][-1].startswith("28112:")
                                                        or r["path"][0].startswith("28112:"))]
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertGreater(res["blockedN"], 1, "the legs of n3 now blocked")

    def test_the_fixture_lines_are_from_paths_form(self):
        # the fixture's lines as from_paths made them from C03 (each stop's
        # street: the last edge of its leg in); from_paths itself: CliTest
        line = self.data["lines"][0]
        self.assertEqual([s["id"] for s in line["stops"]], ["hub", "n3", "n6", "n1", "n4", "n2", "n5"])
        self.assertEqual(line["stops"][1]["street"], 28112)
        self.assertEqual(line["stops"][0]["kind"], "hub")


def scene(into_path, out_path, kind="loop1", stop_kind="stop"):
    """A line hub -> S (street 500) -> T (street 600): the leg in of S
    read as into_path, its leg out as out_path."""
    return {
        "lines": [{"line": 1, "kind": kind, "stops": [
            {"id": "hub", "street": None, "kind": "hub"},
            {"id": "S", "street": 500, "kind": stop_kind},
            {"id": "T", "street": 600, "kind": "stop"}]}],
        "reads": [
            {"line": 1, "vehicle": 9, "stopIndex": 1, "path": into_path},
            {"line": 1, "vehicle": 9, "stopIndex": 2, "path": out_path},
            {"line": 1, "vehicle": 9, "stopIndex": 0, "path": ["600:0", "700:1", "800:0"]},
        ],
    }


class RulesTest(unittest.TestCase):
    def test_ii_by_the_lane_dirs(self):
        # 500:4 node0 -> node1, 500:2 node1 -> node0 (each lane's conns
        # against the street's ends): both ways on the stop's street
        data = scene(["800:0", "400:2", "500:4"], ["500:2", "450:1", "600:0"])
        data["laneDirs"] = {"500": {"4": 1, "2": -1}}
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 1)
        self.assertEqual(res["turnbacks"][0]["why"], ["ii"])

    def test_one_way_lanes_are_no_turn_back(self):
        data = scene(["800:0", "400:2", "500:4"], ["500:5", "450:1", "600:0"])
        data["laneDirs"] = {"500": {"4": 1, "5": 1}}
        self.assertEqual(turnback.check(data)["turnbackN"], 0)

    def test_offsets_tell_no_direction(self):
        # an offset's sign is no direction (routing.md:36: every right-hand
        # lane -2): offsets alone leave the lanes unknown, never (ii)
        data = scene(["800:0", "400:2", "500:4"], ["500:2", "450:1", "600:0"])
        data["laneOffsets"] = {"500": {"4": 2.0, "2": -2.0}}
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertTrue({"500:2", "500:4"} <= set(res["unknownLanes"]))
        self.assertEqual(res["ignored"], ["laneOffsets"])
        # beside laneDirs: laneDirs alone decides
        data["laneOffsets"] = {"500": {"4": -2.0, "2": -2.0}}
        data["laneDirs"] = {"500": {"4": 1, "2": -1}}
        self.assertEqual(turnback.check(data)["turnbacks"][0]["why"], ["ii"])
        # 0 (not told by the conns) and junk: unknown
        data = scene(["800:0", "400:2", "500:4"], ["500:2", "450:1", "600:0"])
        data["laneDirs"] = {"500": {"4": 0, "2": True}}
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertTrue({"500:2", "500:4"} <= set(res["unknownLanes"]))
        self.assertNotIn("ignored", res)

    def test_unknown_lanes_are_listed_never_a_turn_back(self):
        data = scene(["800:0", "400:2", "500:4"], ["500:2", "450:1", "600:0"])
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertIn("500:4", res["unknownLanes"])
        self.assertIn("500:2", res["unknownLanes"])

    def test_i_same_street_other_lane(self):
        res = turnback.check(scene(["800:0", "400:2", "500:4"], ["500:4", "400:1", "600:0"]))
        self.assertEqual(res["turnbackN"], 1)
        self.assertEqual(res["turnbacks"][0]["why"], ["i"])
        # the same lane: the same way on, no turn back
        self.assertEqual(turnback.check(scene(["800:0", "400:2", "500:4"], ["500:4", "400:2", "600:0"]))["turnbackN"], 0)

    def test_terminals_out_and_back_ends_and_dead_ends_left_out(self):
        into, out = ["800:0", "400:2", "500:4"], ["500:4", "400:1", "600:0"]
        res = turnback.check(scene(into, out, stop_kind="terminal"))
        self.assertEqual(res["turnbackN"], 0)
        self.assertEqual(res["excluded"][-1]["why"], "terminal")
        data = scene(into, out)
        data["streets"] = [{"id": 500, "node0": 1, "node1": 2}, {"id": 400, "node0": 2, "node1": 3}]
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertIn("deadEnd", [e["why"] for e in res["excluded"]])
        data = scene(into, out)
        data["deadEnds"] = [500]
        self.assertEqual(turnback.check(data)["turnbackN"], 0)
        # an out-and-back: hub, S, T, S - T (its far end) and the first stop
        # left out; S both ways checked
        p2p = {"lines": [{"line": 2, "kind": "p2p", "stops": [
            {"id": "A", "street": 100, "kind": "stop"}, {"id": "S", "street": 500, "kind": "stop"},
            {"id": "T", "street": 600, "kind": "stop"}, {"id": "S", "street": 500, "kind": "stop"}]}], "reads": []}
        res = turnback.check(p2p)
        self.assertEqual(sorted(e["id"] for e in res["excluded"]), ["A", "T"])
        self.assertEqual(res["blockedN"], 4)

    def test_a_short_read_or_another_stops_street_is_no_read(self):
        data = scene(["500:4"], ["500:4", "400:1", "600:0"])
        res = turnback.check(data)
        self.assertEqual(res["turnbackN"], 0)
        self.assertEqual([b["leg"] for b in res["blocked"]], [1])
        data = scene(["800:0", "400:2", "999:4"], ["500:4", "400:1", "600:0"])
        self.assertEqual([b["leg"] for b in turnback.check(data)["blocked"]], [1])

    def test_junk(self):
        self.assertEqual(turnback.check({})["turnbackN"], 0)
        data = scene(["x", None, "800:0", "400:2", "500:4"], ["500:4", "400:1", "bad:1", "600:0"])
        data["reads"].append({"line": 1, "stopIndex": "1", "path": None})
        data["reads"].append({"line": 1, "stopIndex": 1})
        self.assertEqual(turnback.check(data)["turnbackN"], 1)


class CliTest(unittest.TestCase):
    def test_input_file(self):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            self.assertEqual(turnback.main([FIXTURE]), 0)
        res = json.loads(buf.getvalue())
        self.assertEqual(res["turnbackN"], 2)
        self.assertEqual(res["blockedN"], 1)

    def test_paths_and_veh(self):
        data = fixture()
        paths = {"result": {"groups": [{"kind": "loop", "lines": [{"line": 1, "stops": ["hub", "S", "T"], "legs": [
            {"edges": [30088, 500]}, {"edges": [500, 400, 600]}, {"edges": [600, 30089]}]}]}]}}
        veh = {"value": {"veh": [
            {"line": 1, "vehicle": 9, "stopIndex": 1, "path": ["6022:6", "400:2", "500:4"]},
            {"line": 1, "vehicle": 9, "stopIndex": 2, "path": ["500:4", "400:1", "600:0"]},
            {"line": 1, "vehicle": 9, "stopIndex": 0, "path": ["600:0", "30089:1", "6022:1"]}]}}
        # (the eval's answer: laneDirs under value)
        lanes = {"ok": True, "value": {"laneDirs": data["laneDirs"]}}
        with tempfile.TemporaryDirectory() as d:
            files = {}
            for name, value in (("paths", paths), ("veh", veh), ("lanes", lanes)):
                files[name] = os.path.join(d, name + ".json")
                with open(files[name], "w", encoding="utf-8") as f:
                    # (a tf3ctl progress line before the answer)
                    f.write("progress...\n" + json.dumps(value))
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                turnback.main(["--paths", files["paths"], "--veh", files["veh"], "--lanes", files["lanes"],
                               "--terminals", "T"])
        res = json.loads(buf.getvalue())
        self.assertEqual(res["turnbackN"], 1)
        self.assertEqual(res["turnbacks"][0]["id"], "S")
        self.assertEqual(res["blockedN"], 0)
        self.assertIn("terminal", [e["why"] for e in res["excluded"]])


if __name__ == "__main__":
    unittest.main()

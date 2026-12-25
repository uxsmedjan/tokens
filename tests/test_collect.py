"""Accounting regressions using only synthetic local history."""

from compression import zstd
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

from macos import collect


class CollectorTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.enterContext(patch.object(collect, "HOME", self.home))
        self.logs = self.home / ".codex/sessions"
        self.logs.mkdir(parents=True)

    def codex(self, name, events, *, model="gpt-5.4", meta=None, turn=None, compressed=False):
        records = [{"type": "session_meta", "payload": {"id": name} if meta is None else meta}]
        for second, inputs, output, total in events:
            usage = dict(input_tokens=inputs, output_tokens=output, total_tokens=inputs + output)
            info = dict(last_token_usage=usage, total_token_usage={"total_tokens": total})
            records.append({"type": "turn_context", "payload": {"model": model, "turn_id": turn}})
            records.append({"type": "event_msg", "timestamp": stamp(second),
                            "payload": {"type": "token_count", "info": info}})
        raw = "".join(json.dumps(r) + "\n" for r in records).encode()
        target = self.logs / (name + (".jsonl.zst" if compressed else ".jsonl"))
        target.write_bytes(zstd.compress(raw) if compressed else raw)
        return target

    def test_bad_metadata_keeps_all_valid_usage(self):
        self.codex("first", [(1, 100, 10, 110)])
        self.codex("second", [(2, 100, 10, 110)])
        for meta in ({"id": {"malformed": True}}, {"id": "bad", "forked_from_id": ["first"]},
                     {"id": "bad", "parent_thread_id": {}}, ["malformed"]):
            with self.subTest(meta=meta):
                self.codex("bad", [(3, 100, 10, 110)], meta=meta)
                report = collect.collect()
                self.assertEqual(tokens(report), 330)
                self.assertEqual(report["skipped"][1], 1)

    def test_bad_usage_record_does_not_hide_the_next_event(self):
        target = self.codex("example", [(1, 100, 10, 110)])
        with target.open("ab") as log:
            log.write(b'{"type":"event_msg","payload":{"type":"token_count","info":["bad"]}}\n')
        self.codex("later", [(2, 200, 20, 220)])
        report = collect.collect()
        self.assertEqual(tokens(report), 330)
        self.assertEqual(report["skipped"][1], 1)

    def test_subtask_is_not_a_fork_even_when_counters_match(self):
        self.codex("root", [(1, 1000, 100, 1100)])
        self.codex("sub", [(2, 1000, 100, 1100)], model="gpt-6.2-astra",
                   meta={"id": "sub", "parent_thread_id": "root"})
        report = collect.collect()
        self.assertEqual(tokens(report), 2200)
        self.assertAlmostEqual(sum(sum(row["usd"]) for row in report["rows"]), .016)

    def test_equal_events_in_different_threads_are_independent(self):
        same = [(1, 1000, 100, 1100)]
        self.codex("a", same)
        self.codex("b", same, meta={"id": "b", "parent_thread_id": "a"})
        self.codex("mirror", same, meta={"session_id": "a"}, compressed=True)
        self.assertEqual(tokens(collect.collect()), 2200)

    def test_nested_fork_history_with_fresh_timestamps_counts_once(self):
        self.codex("root", [(1, 1000, 100, 1100)], compressed=True)
        self.codex("child", [(2, 1000, 100, 1100), (3, 50, 10, 1160)],
                   meta={"id": "child", "forked_from_id": "root"})
        self.codex("nested", [(4, 1000, 100, 1100), (5, 50, 10, 1160), (6, 60, 10, 1230)],
                   meta={"id": "nested", "forked_from_id": "child"})
        cache = {}
        for _ in range(2):
            report = collect.collect(cache)
            self.assertEqual(tokens(report), 1230)
            self.assertAlmostEqual(sum(report["rows"][0]["usd"]), .004575)

    def test_fork_cannot_inherit_a_later_parent_event(self):
        self.codex("root", [(1, 1000, 100, 1100), (8, 270, 30, 1400)])
        self.codex("child", [(2, 1000, 100, 1100), (3, 270, 30, 1400)],
                   model="gpt-6.2-astra", meta={"id": "child", "forked_from_id": "root"})
        report = collect.collect()
        self.assertEqual(tokens(report), 1700)
        child = next(r for r in report["rows"] if r["name"] == "GPT-6.2 Astra")
        self.assertEqual(child["tokens"], [270, 0, 0, 30, 0])

    def test_parent_events_after_fork_creation_are_not_replays(self):
        self.codex("root", [(1, 100, 10, 110), (5, 200, 20, 330)])
        self.codex("child", [(3, 100, 10, 110), (6, 200, 20, 330)],
                   meta={"id": "child", "forked_from_id": "root", "timestamp": stamp(2)})
        self.assertEqual(tokens(collect.collect()), 550)

    def test_turn_identity_distinguishes_replay_from_matching_new_usage(self):
        self.codex("root", [(1, 100, 10, 110)], turn="original")
        for field in ("forked_from_id", "parent_thread_id"):
            for turn, expected in (("original", 110), ("other", 220)):
                with self.subTest(field=field, turn=turn):
                    self.codex("child", [(2, 100, 10, 110)], turn=turn,
                               meta={"id": "child", field: "root"})
                    self.assertEqual(tokens(collect.collect()), expected)

    def test_equal_counts_after_divergence_are_real_usage(self):
        self.codex("root", [(1, 100, 10, 110), (2, 20, 10, 140), (3, 10, 10, 160)])
        self.codex("child", [(4, 100, 10, 110), (5, 15, 15, 140), (6, 10, 10, 160)],
                   meta={"id": "child", "forked_from_id": "root"})
        self.assertEqual(tokens(collect.collect()), 210)

    def test_cached_child_is_reconciled_when_parent_becomes_available(self):
        self.codex("child", [(2, 100, 10, 110), (3, 20, 10, 140)],
                   meta={"id": "child", "forked_from_id": "root"})
        cache = {}
        self.assertEqual(tokens(collect.collect(cache)), 140)
        parent = self.codex("root", [(1, 100, 10, 110), (5, 40, 10, 160)], compressed=True)
        self.assertEqual(tokens(collect.collect(cache)), 190)
        parent.unlink()
        self.assertEqual(tokens(collect.collect(cache)), 140)

    def test_bad_counter_cannot_hide_other_codex_sessions(self):
        target = self.codex("bad", [(1, 200, 20, 220)])
        records = [json.loads(line) for line in target.read_text().splitlines()]
        info = records[-1]["payload"]["info"]
        info["last_usage_includes_reasoning"] = False
        info["last_token_usage"]["reasoning_output_tokens"] = []
        target.write_text("\n".join(map(json.dumps, records)))
        self.codex("good", [(2, 100, 10, 110)])
        report = collect.collect()
        self.assertEqual(tokens(report), 110)
        self.assertEqual(report["skipped"][1], 1)

    def opencode(self, models, *, output=100, reasoning=0):
        folder = self.home / ".local/share/opencode"
        folder.mkdir(parents=True)
        db = sqlite3.connect(folder / "opencode.db")
        self.addCleanup(db.close)
        with db:
            db.execute("CREATE TABLE session_message (id, session_id, time_created, data)")
            for index, (model, cost) in enumerate(models):
                data = {"model": {"id": model, "providerID": "opencode"},
                        "tokens": {"input": 1000, "output": output, "reasoning": reasoning}}
                if cost is not None:
                    data["cost"] = cost
                db.execute("INSERT INTO session_message VALUES (?, ?, ?, ?)",
                           (index, "local-test", 1796947200000, json.dumps(data)))

    def test_negative_output_keeps_the_completion_total(self):
        self.opencode([("gpt-5.4", None)], output=-30, reasoning=100)
        report = collect.collect()
        self.assertEqual(report["rows"][0]["tokens"], [1000, 0, 0, 0, 70])
        self.assertEqual(report["skipped"][2], 0)

    def test_unrecognized_suffix_is_not_evidence_of_free_usage(self):
        self.opencode([("custom-free", None), ("custom:free", 0), ("custom-free", .05)])
        report = collect.collect()
        rows = {r["method"]: r for r in report["rows"]}
        self.assertEqual(set(rows), {"missing", "log"})
        self.assertEqual(sum(rows["missing"]["tokens"]), 2200)
        self.assertEqual(sum(rows["log"]["usd"]), .05)
        self.assertNotIn("custom", json.dumps(report))

    def test_recognized_free_models_and_positive_costs(self):
        models = ["big-pickle", "deepseek-v4-flash-free", "deepseek-v4.1-flash-free",
                  "minimax-m2.5-free", "minimax-m3-free", "ring-2.6-1t-free",
                  "nex-agi/nex-n2-pro:free", "x-preview-f-free", "beam-free"]
        self.opencode([(m, None) for m in models] + [("opencode/beam-free", .25)])
        self.codex("review", [(1, 100, 10, 110)], model="codex-auto-review")
        rows = collect.collect()["rows"]
        free = [r for r in rows if r["method"] == "free"]
        self.assertEqual(len(free), 10)
        self.assertTrue(all(sum(r["usd"]) == 0 for r in free))
        paid = [r for r in rows if r["method"] != "free"]
        self.assertEqual([(r["method"], sum(r["usd"])) for r in paid], [("log", .25)])

    def test_effort_aliases_and_named_log_prices_keep_coverage(self):
        for index, suffix in enumerate(["low", "medium", "high", "xhigh"], 1):
            self.codex(f"effort-{index}", [(index, 1000, 100, 1100)],
                       model=f"gpt-6.2-astra-tiered-{suffix}")
        self.codex("high", [(5, 1000, 100, 1100)], model="gpt-6.2-astra-high")
        self.opencode([(model, .25) for model in ["gemini-4-neon-s", "glm-5.2", "deepseek-v4-flash",
                                                 "minimax-m3.1-flash", "mimo-v2.5-pro"]])
        report = collect.collect()
        self.assertEqual(tokens(report), 11000)
        api = [r for r in report["rows"] if r["method"] == "api"]
        self.assertEqual([r["name"] for r in api], ["GPT-6.2 Astra"])
        self.assertAlmostEqual(sum(api[0]["usd"]), .06)
        logged = [r for r in report["rows"] if r["method"] == "log"]
        self.assertEqual(len(logged), 5)
        self.assertEqual(sum(sum(r["usd"]) for r in logged), 1.25)

    def antigravity(self, started, steps, calls):
        folder = self.home / ".gemini/antigravity/conversations"
        folder.mkdir(parents=True)
        db = sqlite3.connect(folder / "example.db")
        self.addCleanup(db.close)
        with db:
            db.execute("CREATE TABLE trajectory_metadata_blob (data)")
            db.execute("CREATE TABLE steps (idx, metadata)")
            db.execute("CREATE TABLE gen_metadata (idx, data)")
            db.execute("INSERT INTO trajectory_metadata_blob VALUES (?)", (pb({2: pb({1: started})}),))
            db.executemany("INSERT INTO steps VALUES (?, ?)", steps.items())
            for index, (step, inputs) in enumerate(calls):
                usage = pb({2: inputs, 3: 10, 10: 10, 11: b"call-%d" % index})
                row = {1: pb({4: usage, 19: b"gemini-4-neon"})}
                if step is not None:
                    row[2] = varint(step) + varint(step + 1)
                db.execute("INSERT INTO gen_metadata VALUES (?, ?)", (index, pb(row)))

    def test_antigravity_calls_count_on_their_own_day(self):
        started = 1796943600  # 2026-12-11 00:00 in Stockholm
        dated = {step: pb({1: pb({1: started + days * 86400})})
                 for step, days in ((1, 0), (127, 1), (300, 2))}
        self.antigravity(started, dated | {400: b"\xff", 500: None},
                         [(1, 100), (127, 200), (300, 400), (None, 1), (400, 2), (500, 3), (600, 4)])
        report = collect.collect()
        self.assertEqual({r["date"]: r["tokens"][0] for r in report["rows"]},
                         {"2026-12-11": 110, "2026-12-12": 200, "2026-12-13": 400})
        self.assertEqual(report["skipped"][3], 0)


def varint(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    return bytes([*out, value])


def pb(fields):
    """Encode one protobuf level from integers and bytes."""
    return b"".join(varint(k << 3) + varint(v) if isinstance(v, int)
                    else varint(k << 3 | 2) + varint(len(v)) + v for k, v in fields.items())


def stamp(second):
    return f"2026-12-11T00:00:{second:02d}Z"


def tokens(report):
    return sum(sum(row["tokens"]) for row in report["rows"])

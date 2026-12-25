"""Collect local usage for the Tokens macOS app. Requires Python 3.14+ for Zstandard."""

from collections import Counter, defaultdict
from contextlib import closing
from datetime import datetime
import json
import re
from pathlib import Path
import sqlite3
import stat
import sys
from typing import NamedTuple
from zoneinfo import ZoneInfo
from compression import zstd

HOME = Path.home()
TZ = ZoneInfo("Europe/Stockholm")
TOOLS = ["Claude Code", "Codex", "OpenCode", "Antigravity"]
# USD per million: input, cache read, short write, output, long write.
# Standard API rates from the provider price pages linked in Settings,
# supplemented by OpenCode's console catalog for models it serves.
RATES = {
    "claude-fable-5-2": ("Fable 5.2", 8, .20, 10, 40, 16),
    "claude-fable-5-1": ("Fable 5.1", 10, .25, 12.5, 50, 20),
    "claude-fable-5": ("Fable 5", 10, 1, 12.5, 50, 20),
    "claude-mythos-5-2": ("Mythos 5.2", 8, .20, 10, 40, 16),
    "claude-mythos-5-1": ("Mythos 5.1", 10, .25, 12.5, 50, 20),
    "claude-mythos-5": ("Mythos 5", 10, 1, 12.5, 50, 20),
    "claude-opus-5-5": ("Opus 5.5", 4, .20, 5, 20, 8),
    "claude-opus-5": ("Opus 5", 5, .50, 6.25, 25, 10),
    "claude-opus-4-8": ("Opus 4.8", 5, .50, 6.25, 25, 10),
    "claude-opus-4-7": ("Opus 4.7", 5, .50, 6.25, 25, 10),
    "claude-opus-4-6": ("Opus 4.6", 5, .50, 6.25, 25, 10),
    "claude-opus-4-5": ("Opus 4.5", 5, .50, 6.25, 25, 10),
    "claude-opus-4-1": ("Opus 4.1", 15, 1.50, 18.75, 75, 30),
    "claude-opus-4": ("Opus 4", 15, 1.50, 18.75, 75, 30),
    "claude-sonnet-5-5": ("Sonnet 5.5", 2, .10, 2.5, 10, 4),
    "claude-sonnet-5": ("Sonnet 5", 2, .20, 2.5, 10, 4),
    "claude-sonnet-4-6": ("Sonnet 4.6", 3, .30, 3.75, 15, 6),
    "claude-sonnet-4-5": ("Sonnet 4.5", 3, .30, 3.75, 15, 6),
    "claude-sonnet-4": ("Sonnet 4", 3, .30, 3.75, 15, 6),
    "claude-3-7-sonnet": ("Sonnet 3.7", 3, .30, 3.75, 15, 6),
    "claude-3-5-sonnet": ("Sonnet 3.5", 3, .30, 3.75, 15, 6),
    "claude-haiku-5-5": ("Haiku 5.5", .10, .01, .125, .50, .20),
    "claude-haiku-4-5": ("Haiku 4.5", 1, .10, 1.25, 5, 2),
    "claude-3-5-haiku": ("Haiku 3.5", .80, .08, 1, 4, 1.60),
    "gpt-6.3-astra": ("GPT-6.3 Astra", 8, .40, 10, 40, 20),
    "gpt-6.2-astra": ("GPT-6.2 Astra", 8, .40, 10, 40, 20),
    "gpt-6.2-sol": ("GPT-6.2 Sol", 2, .10, 2.5, 10, 5),
    "gpt-6.1-sol": ("GPT-6.1 Sol", 2, .10, 2.5, 10, 5),
    "gpt-6.1-terra": ("GPT-6.1 Terra", 1, .05, 1.25, 5, 2.5),
    "gpt-6-astra": ("GPT-6 Astra", 10, 1, 12.5, 50, 25),
    "gpt-6-sol": ("GPT-6 Sol", 2, .20, 2.5, 10, 5),
    "gpt-6-luna": ("GPT-6 Luna", .10, .01, .125, .50, .25),
    "gpt-5.6-sol": ("GPT-5.6 Sol", 5, .50, 6.25, 30, 0),
    "gpt-5.6-terra": ("GPT-5.6 Terra", 2, .20, 2.5, 12, 0),
    "gpt-5.6-luna": ("GPT-5.6 Luna", .20, .02, .25, 1.20, 0),
    "gpt-5.5-pro": ("GPT-5.5 Pro", 30, 30, 0, 180, 0),
    "gpt-5.5": ("GPT-5.5", 5, .50, 0, 30, 0),
    "gpt-5.4-pro": ("GPT-5.4 Pro", 30, 30, 0, 180, 0),
    "gpt-5.4-mini": ("GPT-5.4 Mini", .75, .075, 0, 4.50, 0),
    "gpt-5.4-nano": ("GPT-5.4 Nano", .20, .02, 0, 1.25, 0),
    "gpt-5.4": ("GPT-5.4", 2.50, .25, 0, 15, 0),
    "gpt-5.3-codex": ("GPT-5.3 Codex", 1.75, .175, 0, 14, 0),
    "gpt-5.3-codex-spark": ("GPT-5.3 Codex Spark", 1.75, .175, 0, 14, 0),
    "gpt-5.2": ("GPT-5.2", 1.75, .175, 0, 14, 0),
    "gpt-5.2-codex": ("GPT-5.2 Codex", 1.75, .175, 0, 14, 0),
    "gpt-5.1": ("GPT-5.1", 1.25, .125, 0, 10, 0),
    "gpt-5.1-codex": ("GPT-5.1 Codex", 1.25, .125, 0, 10, 0),
    "gpt-5.1-codex-max": ("GPT-5.1 Codex Max", 1.25, .125, 0, 10, 0),
    "gpt-5.1-codex-mini": ("GPT-5.1 Codex Mini", .25, .025, 0, 2, 0),
    "gpt-5": ("GPT-5", 1.25, .125, 0, 10, 0),
    "gpt-5-codex": ("GPT-5 Codex", 1.25, .125, 0, 10, 0),
    "gpt-5-mini": ("GPT-5 Mini", .25, .025, 0, 2, 0),
    "gpt-5-nano": ("GPT-5 Nano", .05, .005, 0, .40, 0),
    "gemini-4-neon": ("Gemini 4 Neon", 3, .15, 0, 15, 0),
    "gemini-4-carbon": ("Gemini 4 Carbon", 4, .20, 0, 20, 0),
    "gemini-4-argon": ("Gemini 4 Argon", 4, .20, 0, 20, 0),
    "gemini-4-hydrogen": ("Gemini 4 Hydrogen", 1.50, .075, 0, 7.50, 0),
    "gemini-3.8-flash": ("Gemini 3.8 Flash", .75, .075, 0, 3.75, 0),
    "gemini-3.7-flash": ("Gemini 3.7 Flash", .75, .075, 0, 3.75, 0),
    "gemini-3.6-flash": ("Gemini 3.6 Flash", .75, .075, 0, 3.75, 0),
    "gemini-3.5-flash": ("Gemini 3.5 Flash", 1.50, .15, 0, 9, 0),
    "gemini-3.5-flash-lite": ("Gemini 3.5 Flash Lite", .30, .03, 0, 2.50, 0),
    "gemini-3.1-pro-preview": ("Gemini 3.1 Pro", 2, .20, 0, 12, 0),
    "gemini-3.1-flash-lite": ("Gemini 3.1 Flash Lite", .25, .025, 0, 1.50, 0),
    "gemini-3-pro-preview": ("Gemini 3 Pro", 2, .20, 0, 12, 0),
    "gemini-3-flash-preview": ("Gemini 3 Flash", .50, .05, 0, 3, 0),
    "gemini-2.5-pro": ("Gemini 2.5 Pro", 1.25, .125, 0, 10, 0),
    "gemini-2.5-flash": ("Gemini 2.5 Flash", .30, .03, 0, 2.50, 0),
    "kimi-k3.1-pro": ("Kimi K3.1 Pro", 2, .20, 2, 10, 2),
    "kimi-k3": ("Kimi K3", 3, .30, 3, 15, 3),
    "kimi-k2.6": ("Kimi K2.6", .95, .16, 0, 4, 0),
    "kimi-k2.5": ("Kimi K2.5", .60, .10, 0, 3, 0),
    "deepseek-v4.1-flash": ("DeepSeek V4.1 Flash", .12, .0024, 0, .48, 0),
    "deepseek-v4.1-flash-ultra-fast": ("DeepSeek V4.1 Flash Ultra Fast", 1.2, .024, 0, 4.8, 0),
    "deepseek-v4-pro": ("DeepSeek V4 Pro", 1.74, .145, 0, 3.48, 0),
    "minimax-m3": ("MiniMax M3", .30, .06, 0, 1.2, 0),
    "minimax-m2.7": ("MiniMax M2.7", .30, .06, 0, 1.2, 0),
    "minimax-m2.5": ("MiniMax M2.5", .30, .06, 0, 1.2, 0),
    "glm-5.3": ("GLM 5.3", .56, .104, 0, 1.76, 0),
    "glm-5.3-flash": ("GLM 5.3 Flash", .15, .03, 0, .50, 0),
    "qwen3.8-max": ("Qwen3.8 Max", 2, .25, 2.5, 6, 2.5),
    "qwen3.8-flash": ("Qwen3.8 Flash", .15, .016, .2, .47, .2),
    "qwen3.8-omni-flash": ("Qwen3.8 Omni Flash", .113, .014, .113, .382, .113),
    "qwen3.6-plus": ("Qwen3.6 Plus", .5, .05, .625, 3, .625),
    "qwen3.5-plus": ("Qwen3.5 Plus", .2, .02, .25, 1.2, .25),
}
# Only these resolved identifiers establish free usage without a reported fee.
FREE = {
    "codex-auto-review": "Codex Auto Review",
    "deepseek-v4-flash-free": "DeepSeek V4 Flash Free",
    "deepseek-v4.1-flash-free": "DeepSeek V4.1 Flash Free",
    "minimax-m2.5-free": "MiniMax M2.5 Free",
    "minimax-m3-free": "MiniMax M3 Free",
    "ring-2.6-1t-free": "Ring 2.6 1T Free",
    "nex-n2-pro:free": "Nex N2 Pro Free",
    "x-preview-f-free": "X Preview F Free",
    "beam-free": "Beam Free",
    "big-pickle": "Big Pickle",
}

# Only display known model names. Never export arbitrary user-defined aliases.
OTHER = {
    **FREE,
    "deepseek-v4-flash": "DeepSeek V4 Flash",
    "glm-5.2": "GLM 5.2",
    "glm-5.4": "GLM 5.4",
    "mimo-v2.5-pro": "MiMo V2.5 Pro",
    "minimax-m3.1-flash": "MiniMax M3.1 Flash",
    "minimax-m4": "MiniMax M4",
    "qwen4-max": "Qwen4 Max",
    "qwen3.8-27b": "Qwen3.8 27B",
    "qwen3.8:27b-mlx-8bit": "Qwen3.8 27B MLX",
    "gemini-4-neon-s": "Gemini 4 Neon S",
    "extra": "Other usage",
    "local": "Local models",
    "unlisted": "Model not in price list",
    None: "Model name missing",
}

ALIASES = {
    "gemini-3.1-pro": "gemini-3.1-pro-preview",
    "gemini-3.1-pro-high": "gemini-3.1-pro-preview",
    "gemini-3.1-pro-low": "gemini-3.1-pro-preview",
    "gemini-3-pro": "gemini-3-pro-preview",
    "gemini-3-pro-high": "gemini-3-pro-preview",
    "gemini-3-pro-low": "gemini-3-pro-preview",
    "gemini-3-flash": "gemini-3-flash-preview",
    "gemini-3-flash-a": "gemini-3-flash-preview",
    "gemini-3.1-flash-lite-preview": "gemini-3.1-flash-lite",
}


def resolve_model(raw):
    """Resolve explicit versioned IDs only. Never infer a version from a family."""
    if not isinstance(raw, str) or not raw.strip():
        return None
    if raw in RATES or raw in OTHER:
        return raw
    key = raw.strip().lower()
    key = re.sub(r"^(?:openrouter/)?(?:openai|anthropic|google|models|moonshotai|deepseek|qwen|minimax|z-ai|opencode|opencode-go|nex-agi)/", "", key)
    if key.startswith(("anthropic.", "us.anthropic.", "eu.anthropic.", "apac.anthropic.", "global.anthropic.")):
        key = key.split("anthropic.", 1)[1]
        key = re.sub(r"-v\d+:\d+$", "", key)
    if key.startswith(("claude-", "gpt-")):
        key = key.removesuffix("[1m]").removesuffix("-latest")
        key = re.sub(r"(?:-|@)20\d\d-?\d\d-?\d\d$", "", key)
    if key.startswith("claude-"):
        key = key.replace(".", "-")
    key = ALIASES.get(key, key)
    if key not in RATES and key not in OTHER:
        base = re.sub(r"(?:-tiered)?-(?:low|medium|high|xhigh)$", "", key)
        base = ALIASES.get(base, base)
        if base in RATES:
            key = base
    return key if key in RATES or key in OTHER else "unlisted"


def day(value):
    if isinstance(value, (int, float)):
        t = datetime.fromtimestamp(value, TZ)
    else:
        t = datetime.fromisoformat(value).astimezone(TZ)
    return t.date().isoformat()


def pricing(model, counts, long_write=0):
    i, r, w, o, t = counts
    _, a, b, c, d, e = RATES[model]
    if model == "claude-haiku-5-5" and i + r + w > 100_000:
        a, b, c, d, e = .5, .05, .625, 2.5, 1
    prompt = i + r + w
    long_gpt = (model.startswith(("gpt-6.", "gpt-6-", "gpt-5.6-"))
                or model in {"gpt-5.4", "gpt-5.4-pro", "gpt-5.5"})
    long_200k = model in {"claude-sonnet-4", "claude-sonnet-4-5", "gemini-2.5-pro",
                          "gemini-3-pro-preview", "gemini-3.1-pro-preview"}
    if (long_gpt and prompt > 272_000) or (long_200k and prompt > 200_000):
        a, b, c, d, e = 2*a, 2*b, 2*c, 1.5*d, 2*e
    return [v / 1e6 for v in (i*a, r*b, (w-long_write)*c + long_write*e, o*d, t*d)]


def valid_counts(counts):
    return all(type(v) is int and 0 <= v < 10**12 for v in counts)


class Report:
    def __init__(self):
        self.rows = {}
        self.skipped = Counter()
        self.unclassified = Counter()

    def add(self, date, tool, model, counts, *, long_write=0, unknown_write=0,
            local=False, reported=0):
        if not valid_counts(counts):
            self.skipped[tool] += 1
            return
        if not any(counts):
            return
        model = resolve_model(model)
        if local and (model not in OTHER or model in (None, "unlisted")):
            model = "local"
        free = reported <= 0 and model in FREE
        name = RATES[model][0] if model in RATES else OTHER[model]
        method = ("local" if local else "free" if free
                  else "api" if model in RATES else "log" if reported > 0 else "missing")
        key = (date, tool, name, method)
        if key not in self.rows:
            self.rows[key] = dict(date=date, tool=tool, name=name, method=method,
                                  tokens=[0]*5, usd=[0]*6, unspecified=0, premium=0)
        row = self.rows[key]
        cost = pricing(model, counts, long_write) if method == "api" else [0]*5
        for j, v in enumerate(counts):
            row["tokens"][j] += v
            row["usd"][j] += cost[j]
        if method == "log":
            row["usd"][5] += reported
        if method == "api" and unknown_write:
            row["unspecified"] += unknown_write
            row["premium"] += (pricing(model, counts, long_write+unknown_write)[2] - cost[2])


def records(file, tool, report):
    try:
        with (zstd.open(file) if file.suffix == ".zst" else file.open("rb")) as stream:
            for raw in stream:
                if tool == 0:
                    if b'"usage"' not in raw or b'"assistant"' not in raw:
                        continue
                elif not any(tag in raw[:256] for tag in (b'"session_meta"', b'"turn_context"', b'"token_count"')):
                    continue
                try:
                    item = json.loads(raw)
                    if isinstance(item, dict):
                        yield item
                except (ValueError, RecursionError):
                    report.skipped[tool] += 1
    except (OSError, EOFError, zstd.ZstdError):
        report.skipped[tool] += 1


def claude_events(file, report):
    for x in records(file, 0, report):
        if x.get("type") != "assistant":
            continue
        try:
            msg = x.get("message") or {}
            u = msg.get("usage")
            if not u:
                continue
            key = msg.get("id") or x.get("requestId") or x.get("uuid")
            w = u.get("cache_creation_input_tokens", 0)
            ttl = u.get("cache_creation") or {}
            hour = min(w, ttl.get("ephemeral_1h_input_tokens", 0))
            unknown = max(0, w - hour - ttl.get("ephemeral_5m_input_tokens", 0))
            think = (u.get("output_tokens_details") or {}).get("thinking_tokens", 0)
            counts = (u.get("input_tokens", 0), u.get("cache_read_input_tokens", 0), w,
                      u.get("output_tokens", 0) - think, think)
            if sum(counts):
                yield key, day(x["timestamp"]), msg.get("model"), counts, hour, unknown
        except (ValueError, KeyError, TypeError, AttributeError):
            report.skipped[0] += 1


class CodexEvent(NamedTuple):
    time: float
    marker: int | None
    total: int | None
    counts: tuple
    model: str | None
    turn: str | None


class CodexLog(NamedTuple):
    session: str | None
    parent: str | None
    forked: bool
    created: float | None
    events: list[CodexEvent]
    unclassified: Counter

    def replay_length(self, parent_events):
        # A fork can copy a prefix with new timestamps. Stop at the first
        # divergence, even if later requests happen to have identical counts.
        length = 0
        for event, original in zip(self.events, parent_events):
            if self.created is not None and original.time > self.created:
                break
            if original.time > event.time or event.marker is None:
                break
            if event.turn and original.turn:
                if event.turn != original.turn:
                    break
            elif not self.forked:
                # parent_thread_id alone also describes independent subtasks.
                break
            if (event.marker, event.total, event.counts) != (original.marker, original.total, original.counts):
                break
            length += 1
        return length


def codex_file(file, report):
    session_id, parent_id, created = None, None, None
    forked = False
    saw_meta = False
    previous_total, model, turn = None, None, None
    events = []
    for x in records(file, 1, report):
        p = x.get("payload")
        if x.get("type") == "session_meta":
            # A fork can contain its ancestor's metadata after its own header.
            if saw_meta:
                continue
            saw_meta = True
            fields = ("id", "session_id", "forked_from_id", "parent_thread_id")
            if not isinstance(p, dict) or any(
                v is not None and (not isinstance(v, str) or not v.strip())
                for v in (p.get(k) for k in fields)
            ):
                report.skipped[1] += 1
                continue
            session_id = p.get("id") or p.get("session_id")
            forked = bool(p.get("forked_from_id"))
            parent_id = p.get("forked_from_id") or p.get("parent_thread_id")
            timestamp = p.get("timestamp") or x.get("timestamp")
            if parent_id and timestamp is not None:
                try:
                    created = datetime.fromisoformat(timestamp).timestamp()
                except (ValueError, TypeError, OSError, OverflowError):
                    report.skipped[1] += 1
                    parent_id = None
            continue
        if not isinstance(p, dict):
            report.skipped[1] += 1
            continue
        if x.get("type") == "turn_context":
            model = p.get("model")
            turn = p.get("turn_id") if isinstance(p.get("turn_id"), str) else None
            mode = p.get("collaboration_mode")
            if not model and isinstance(mode, dict) and isinstance(mode.get("settings"), dict):
                model = mode["settings"].get("model")
        if x.get("type") != "event_msg" or p.get("type") != "token_count":
            continue
        try:
            info = p.get("info") or {}
            total = info.get("total_token_usage") or {}
            u = info.get("last_token_usage")
            if not u:
                continue
            # Child runs can inherit millions of parent tokens. Charge the last
            # request only, using the cumulative counter just to detect replays.
            marker = total.get("total_tokens")
            if marker is not None and marker == previous_total:
                continue
            last_total = u.get("total_tokens")
            if any(n is not None and type(n) is not int for n in (marker, last_total)):
                report.skipped[1] += 1
                continue
            cached = u.get("cached_input_tokens", 0)
            writes = u.get("cache_write_input_tokens", 0)
            think = u.get("reasoning_output_tokens", 0)
            output = u.get("output_tokens", 0)
            if info.get("last_usage_includes_reasoning", True):
                output -= think
            counts = (u.get("input_tokens", 0) - cached - writes, cached, writes, output, think)
            if not valid_counts(counts):
                report.skipped[1] += 1
                continue
            if not any(counts) and last_total and last_total > 0:
                # A context-size estimate can also appear as a total-only event.
                report.unclassified["events"] += 1
                report.unclassified["tokens"] += last_total
            else:
                when = datetime.fromisoformat(x["timestamp"]).timestamp()
                resolved = resolve_model(info.get("model") or p.get("model") or model)
                events.append(CodexEvent(when, marker, last_total, counts, resolved, turn))
            previous_total = marker
        except (ValueError, KeyError, TypeError, AttributeError, OSError, OverflowError):
            report.skipped[1] += 1
    return CodexLog(session_id, parent_id, forked, created, events, report.unclassified)


def read_logs(report, tool, files, parser, cache):
    # Replay normalized usage, never the source messages. Deduplicate across
    # files on every pass so moving or removing a log cannot skew the totals.
    previous = cache.get(tool, {})
    current = {}
    seen = set()
    for path in files:
        try:
            meta = path.stat(follow_symlinks=False)
        except OSError:
            report.skipped[tool] += 1
            continue
        if not stat.S_ISREG(meta.st_mode):
            continue
        signature = (path, meta.st_ino, meta.st_size, meta.st_mtime_ns, meta.st_ctime_ns)
        if signature in previous:
            events, unknown = current[signature] = previous[signature]
        else:
            local = Report()
            events = {}
            for key, date, model, counts, hour, unspecified in parser(path, local):
                events.setdefault(key or object(), (date, resolve_model(model), counts, hour, unspecified))
            unknown = local.unclassified
            if local.skipped[tool]:
                report.skipped.update(local.skipped)
            else:
                current[signature] = events, unknown
        report.unclassified.update(unknown)
        for key, (date, model, counts, hour, unspecified) in events.items():
            if key not in seen:
                report.add(date, tool, model, counts, long_write=hour, unknown_write=unspecified)
                seen.add(key)
    cache[tool] = current


def claude(report, cache):
    read_logs(report, 0, (HOME / ".claude/projects").rglob("*.jsonl"), claude_events, cache)


def codex(report, cache):
    files = (p for d in ("sessions", "archived_sessions")
             for p in (HOME / ".codex" / d).rglob("*.jsonl*")
             if p.name.endswith((".jsonl", ".jsonl.zst")))
    previous = cache.get(1, {})
    current = {}
    loaded = []
    for path in files:
        try:
            meta = path.stat(follow_symlinks=False)
        except OSError:
            report.skipped[1] += 1
            continue
        if not stat.S_ISREG(meta.st_mode):
            continue
        signature = (path, meta.st_ino, meta.st_size, meta.st_mtime_ns, meta.st_ctime_ns)
        if signature in previous:
            entry = current[signature] = previous[signature]
        else:
            local = Report()
            entry = codex_file(path, local)
            if local.skipped[1]:
                report.skipped.update(local.skipped)
            else:
                current[signature] = entry
        loaded.append(entry)
    cache[1] = current

    # Keep the original sequences intact: a nested fork can replay its
    # parent's whole history, including events inherited from a grandparent.
    by_id = {}
    for log in loaded:
        if log.session and len(log.events) > len(by_id.get(log.session, ())):
            by_id[log.session] = log.events

    seen = set()
    for log in loaded:
        report.unclassified.update(log.unclassified)
        parent = by_id.get(log.parent, ()) if log.parent != log.session else ()
        inherited = log.replay_length(parent)
        for event in log.events[inherited:]:
            key = (log.session, event)
            if key not in seen:
                report.add(day(event.time), 1, event.model, event.counts)
                seen.add(key)


def database(path):
    # Open active WAL databases read-only. Closed Antigravity files may have
    # no shared memory file, so use immutable mode only without a WAL.
    mode = "?mode=ro" if Path(str(path)+"-wal").exists() else "?mode=ro&immutable=1"
    db = sqlite3.connect(path.as_uri()+mode, uri=True, timeout=1)
    db.execute("PRAGMA query_only=ON")
    db.execute("PRAGMA trusted_schema=OFF")
    db.execute("BEGIN")
    return closing(db)


def opencode(report):
    path = HOME / ".local/share/opencode/opencode.db"
    if not path.is_file() or path.is_symlink():
        return
    with database(path) as db:
        tables = {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        seen = set()
        for messages, sessions, field, provider in [
            ("session_message", "session_v2", "model.id", "model.providerID"),
            ("message", "session", "modelID", "providerID")
        ]:
            if messages not in tables:
                continue
            sums = defaultdict(lambda: [0]*6)
            migrated = set()
            query = f"""SELECT id,session_id,time_created,json_extract(data,'$.{field}'),
                json_extract(data,'$.{provider}'),json_extract(data,'$.tokens'),
                json_extract(data,'$.cost') FROM {messages} WHERE json_type(data,'$.tokens')='object'"""
            for mid, sid, ts, model, source, raw, cost in db.execute(query):
                if mid in seen:
                    migrated.add(sid)
                    continue
                seen.add(mid)
                v = json.loads(raw)
                cache = v.get("cache") or {}
                counts = [v.get("input", 0), cache.get("read", 0), cache.get("write", 0),
                          v.get("output", 0), v.get("reasoning", 0)]
                for j, value in enumerate(counts + [cost or 0]):
                    sums[sid][j] += value
                # Some OpenCode provider adapters subtract reasoning from output and store
                # a negative output while output + reasoning equals the completion total.
                if (type(counts[3]) is int and type(counts[4]) is int
                        and counts[3] < 0 and counts[3] + counts[4] >= 0):
                    counts = [counts[0], counts[1], counts[2], 0, counts[3] + counts[4]]
                local = source in ("ollama", "lmstudio", "llamacpp", "llama.cpp")
                report.add(day(ts/1000), 2, model, counts, local=local, reported=cost or 0)
            # Some OpenCode background usage appears only in session totals.
            fields = "id,time_created,tokens_input,tokens_cache_read,tokens_cache_write,tokens_output,tokens_reasoning,cost"
            columns = {r[1] for r in db.execute(f"PRAGMA table_info({sessions})")}
            if not set(fields.split(",")) <= columns:
                continue
            for sid, ts, *totals in db.execute(f"SELECT {fields} FROM {sessions}"):
                if sid in migrated:
                    continue
                diff = [(a or 0)-b for a, b in zip(totals, sums[sid])]
                if min(diff[:5]) >= 0 and sum(diff[:5]):
                    report.add(day(ts/1000), 2, "extra", diff[:5],
                               reported=diff[5] if diff[5] > 1e-8 else 0)


def wire(data):
    """Read one protobuf level, leaving nested values opaque."""
    pos, out = 0, {}

    def varint():
        nonlocal pos
        num = 0
        for shift in range(0, 70, 7):
            byte = data[pos]
            pos += 1
            num |= (byte & 127) << shift
            if byte < 128:
                return num
        raise ValueError

    while pos < len(data):
        tag = varint()
        kind, field = tag & 7, tag >> 3
        if kind == 0:
            out[field] = varint()
        elif kind in (1, 2, 5):
            n = varint() if kind == 2 else 8 if kind == 1 else 4
            if pos + n > len(data):
                raise ValueError
            out[field] = data[pos:pos+n]
            pos += n
        else:
            raise ValueError
    return out


def call_day(db, steps, start):
    """Date a call by its first step, or by the conversation if that fails."""
    try:
        idx = 0
        for n, byte in enumerate(steps):
            idx |= (byte & 127) << 7*n
            if byte < 128:
                break
        blob = db.execute("SELECT metadata FROM steps WHERE idx=?", (idx,)).fetchone()[0]
        return day(wire(wire(blob)[1])[1])
    except (sqlite3.Error, KeyError, IndexError, ValueError, TypeError,
            OSError, OverflowError):
        return start


def antigravity(report):
    seen = set()
    for folder in ("antigravity-cli", "antigravity", "antigravity-ide"):
        for path in (HOME / ".gemini" / folder / "conversations").glob("*.db"):
            if path.is_symlink():
                continue
            try:
                with database(path) as db:
                    blob = db.execute("SELECT data FROM trajectory_metadata_blob LIMIT 1").fetchone()[0]
                    start = day(wire(wire(blob)[2])[1])
                    for idx, data in db.execute("SELECT idx,data FROM gen_metadata"):
                        call = wire(data)
                        meta = wire(call[1])
                        usage = wire(meta.get(4, b""))
                        if not usage:
                            continue
                        key = usage.get(11) or (path.stem, idx)
                        if key in seen:
                            continue
                        out, think = usage.get(10, 0), usage.get(9, 0)
                        if usage.get(3, 0) != out + think:
                            report.skipped[3] += 1
                            continue
                        model = meta.get(19, b"").decode("ascii", "ignore")
                        counts = [usage.get(k, 0) for k in (2, 5, 4)] + [out, think]
                        report.add(call_day(db, call.get(2), start), 3, model, counts)
                        seen.add(key)
            except (sqlite3.Error, KeyError, IndexError, ValueError, TypeError,
                    AttributeError, OSError, OverflowError):
                report.skipped[3] += 1


def collect(cache=None):
    cache = {} if cache is None else cache
    report = Report()
    for index, reader in enumerate((claude, codex, opencode, antigravity)):
        try:
            if reader in (claude, codex):
                reader(report, cache)
            else:
                reader(report)
        except (sqlite3.Error, ValueError, TypeError, AttributeError, OSError, OverflowError):
            report.skipped[index] += 1
    now = datetime.now(TZ)
    return dict(tools=TOOLS, today=now.date().isoformat(), time=now.strftime("%H.%M"),
                skipped=[report.skipped[i] for i in range(4)],
                unclassified=dict(report.unclassified),
                rows=[report.rows[k] for k in sorted(report.rows)])


if __name__ == "__main__":
    # The menu bar app owns both pipes. EOF releases the in-memory cache.
    cache = {}
    for command in sys.stdin.buffer:
        if command == b"refresh\n":
            print(json.dumps(collect(cache), separators=(",", ":"), allow_nan=False), flush=True)

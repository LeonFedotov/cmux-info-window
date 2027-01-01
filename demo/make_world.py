#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes an invented world for the Info window to read: agents, chats, logs and a stand-in `cmux`.

Everything here is made up. The files have the formats the real tools use, so the pictures in the
README come from the app's own reading, and none of anyone's real work is in them.

    demo/make_world.py demo/world
"""
import json
import os
import random
import struct
import subprocess
import sys
import time
import zlib
from datetime import datetime, timezone
from pathlib import Path

random.seed(7)
WORLD = Path(sys.argv[1]).resolve()
HOME, TEMP, DATA = WORLD / "home", WORLD / "temp", WORLD / "data"
NOW = time.time()
HOUR, DAY = 3600, 86400
OPUS, MYTHOS, FABLE, GPT = "claude-opus-5-6", "claude-mythos-5-2", "claude-fable-5-2", "gpt-6.3-astra"


def line(value):
    return json.dumps(value, separators=(",", ":")) + "\n"


def iso(t):
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def ms(t):
    return int(t * 1000)


COMMANDS = {
    "fieldnotes": [
        ("Run the sync tests", "npm test -- sync", "PASS  test/sync/merge.test.ts\nPASS  test/sync/queue.test.ts\n\nTests: 41 passed, 41 total\nTime:  3.2 s\n"),
        ("Type check the app", "npx tsc --noEmit --diagnostics", "Files:        186\nLines:      24310\nErrors:         0\nTotal time: 2.41s\n"),
        ("Find every call to the old store", "grep -rn 'legacyStore' src", "src/notes/list.ts:18:  legacyStore.load()\nsrc/notes/edit.ts:42:  legacyStore.save(note)\n"),
        ("Commit the merge rules", "git add -A && git commit -m 'Keep both edits'", "[feat/offline-sync 4f1c2aa] Keep both edits\n 2 files changed, 84 insertions(+), 11 deletions(-)\n"),
        ("Show what changed", "git diff --stat", " src/sync/queue.ts | 64 ++++++++++++++++\n src/sync/merge.ts | 31 +++++---\n 2 files changed, 84 insertions(+), 11 deletions(-)\n"),
    ],
    "tidepool": [
        ("Build the firmware", "make -j8", "  CC  src/pump.c\n  CC  src/level.c\n  LD  tidepool.elf\n   text    data     bss\n  48212    1204    9120\n"),
        ("Check the level sensor's readings", "python3 tools/replay.py level.csv", "samples 1200\nmean 41.7 mm\nspread 0.6 mm\n"),
        ("Run the pump tests", "make test", "pump_starts ........ ok\npump_stops ......... ok\ndry_run_guard ...... ok\n3 passed\n"),
    ],
    "bakery-site": [
        ("Build the site", "pnpm build", "vite building for production\n  dist/index.html   4.1 kB\n  dist/app.js      38.6 kB\nbuilt in 1.1 s\n"),
        ("Check the links", "pnpm run links", "checked 128 links, 0 broken\n"),
        ("Publish the site", "npx wrangler pages deploy dist", "Deployment complete\n"),
    ],
}


SAYINGS = ["The tests pass. Next, the edge cases.", "Found it: the queue drops the second edit.", "That reads better now.", "Both versions are kept, newest first.", "I'll try this on a slow connection.", "One test fails. Looking at why.", "Ready for you to look at.", "The numbers match the last run."]

# Tools beyond the shell, as the records name them: (tool, input, what came back).
EXTRA = [
    ("mcp__context7__query-docs", {"query": "indexeddb transactions"}, "3 pages"),
    ("mcp__playwright__browser_navigate", {"url": "http://localhost:5173"}, "ok"),
    ("mcp__linear__get_issue", {"id": "NOTE-12"}, "Offline edits are lost"),
    ("Skill", {"skill": "testing:write-tests"}, "loaded"),
    ("Skill", {"skill": "release-notes"}, "loaded"),
    ("WebSearch", {"query": "three way merge text"}, "8 results"),
    ("Edit", {"file_path": "src/sync/merge.ts"}, "ok"),
    ("Read", {"file_path": "src/sync/queue.ts"}, "ok"),
    ("Grep", {"pattern": "mergeBase"}, "4 matches"),
]


class Chat:
    def __init__(self, n, title, tool, model, project, branch, bursts, **more):
        self.id = f"00000000-0000-4000-8000-{n:012d}"
        self.agent = f"10000000-0000-4000-8000-{n:012d}"
        self.title, self.tool, self.model, self.project, self.branch = title, tool, model, project, branch
        # Each burst: hours ago it began, and how many minutes it lasted.
        self.bursts = [(NOW - hours * HOUR, minutes) for hours, minutes in bursts]
        self.more = more
        self.folder = HOME / "code" / project
        self.slug = str(self.folder).replace("/", "-").replace(".", "-")

    @property
    def last(self):
        return max(min(NOW, start + minutes * 60) for start, minutes in self.bursts)

    @property
    def path(self):
        if self.tool == "claude":
            return HOME / ".claude/projects" / self.slug / f"{self.agent}.jsonl"
        return HOME / ".codex/sessions/demo" / f"rollout-demo-{self.agent}.jsonl"

    def write(self):
        rows, count = [], 0
        codex = self.tool == "codex"
        if codex:
            rows.append({"timestamp": iso(self.bursts[0][0]), "type": "turn_context", "payload": {"model": self.model}})
        for start, minutes in sorted(self.bursts):
            for step in range(int(minutes)):
                t = start + step * 60 + random.randint(0, 40)
                if t > NOW:
                    break
                count += 1
                tokens = random.randint(300, 2600)
                name, command, output = random.choice(COMMANDS[self.project])
                call = f"call_{self.agent[-4:]}_{count}"
                if codex:
                    rows.append({"timestamp": iso(t), "type": "event_msg", "payload": {"type": "token_count", "info": {"last_token_usage": {"output_tokens": tokens}}}})
                    if step % 2 == 0:
                        rows.append({"timestamp": iso(t), "type": "response_item", "payload": {"type": "function_call", "name": "shell", "arguments": json.dumps({"cmd": command}), "call_id": call}})
                        rows.append({"timestamp": iso(t + 4), "type": "response_item", "payload": {"type": "function_call_output", "call_id": call, "output": output}})
                    continue
                part = {"type": "tool_use", "id": call, "name": "Bash", "input": {"command": command, "description": name}} if step % 2 == 0 else {"type": "text", "text": random.choice(SAYINGS)}
                if step % 4 == 1:
                    tool, given, output = random.choice(EXTRA)
                    part = {"type": "tool_use", "id": call, "name": tool, "input": given}
                if step % 13 == 7:
                    rows.append({"type": "user", "timestamp": iso(t - 2), "message": {"role": "user", "content": random.choice(["Looks good, keep going.", "Can you check that on a slow connection?", "Use the same words as the help page."])}})
                rows.append({"type": "assistant", "timestamp": iso(t), "message": {"model": self.model, "id": f"msg_{self.agent[-4:]}{count}", "role": "assistant", "content": [part], "usage": {"output_tokens": tokens}}})
                if part["type"] == "tool_use":
                    rows.append({"type": "user", "timestamp": iso(t + random.randint(2, 30)), "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": call, "content": output}]}})
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text("".join(line(r) for r in rows))
        self.count = count

    def session(self):
        working = self.more.get("working")
        return {
            "sessionId": self.id, "agentSessionId": self.agent, "title": self.title, "harness": self.tool, "family": self.more.get("family", self.tool), "model": self.model,
            "effort": self.more.get("effort", "high"), "cwd": str(self.folder), "gitBranch": self.branch, "indicator": "working" if working else "done",
            "turn": {"startedAt": ms(NOW - working[1]), "wchan": {"title": working[0]}} if working else None, "updatedAt": ms(NOW if working else self.last),
            "pendingPermissions": self.more.get("asks", 0), "lastMessage": {"text": self.more.get("says", "")}, "createdAt": ms(min(b[0] for b in self.bursts)), "createdBy": {"kind": "person", "workspace": self.project}, "mcpServers": [{"name": n, "status": "connected"} for n in ("context7", "playwright", "linear")],
            "startedBy": self.more.get("by"), "parentId": self.more.get("fork"), "turnCount": self.more.get("turns", 6), "recentSubagents": self.more.get("subs", []),
            "usageStats": {"contextTokens": self.more.get("context", 120_000), "contextWindow": self.more.get("window", 1_000_000), "tokens24h": self.more.get("tokens", 2_400_000)},
            "usageLimits": {"windows": self.more.get("limits", [])}, "pullRequests": self.more.get("pulls", []), "lastTurn": {"status": "completed"}, "agent_link": f"cmux://agent/{self.tool}/{self.agent}",
        }

    def record(self):
        return {
            "key": f"{self.tool}:{self.agent}", "harness": {"claude": "claude-code"}.get(self.tool, self.tool), "sessionId": self.agent, "title": self.title, "cwd": str(self.folder),
            "preview": self.more.get("says", ""), "messageCount": self.count * 2, "createdMs": ms(min(b[0] for b in self.bursts)), "updatedMs": ms(self.last), "sourcePath": str(self.path),
        }


CLAUDE_LIMITS = [{"id": "session", "usedPercent": 34, "resetsAt": ms(NOW + 2.6 * HOUR)}, {"id": "weekly", "usedPercent": 71, "resetsAt": ms(NOW + 2.2 * DAY)}]
lead = Chat(1, "Add offline sync to the notes app", "claude", OPUS, "fieldnotes", "feat/offline-sync", [(75, 90), (51, 140), (27, 110), (6.5, 70), (3.4, 95), (0.8, 48)],
            working=("Run the full test suite", 760), context=412_000, turns=38, tokens=18_600_000, effort="xhigh", limits=CLAUDE_LIMITS, pulls=["https://github.com/example/fieldnotes/pull/42"],
            subs=[{"id": "s/1", "title": "Compare merge strategies", "state": "running"}, {"id": "s/2", "title": "Read the storage docs", "state": "done"}, {"id": "s/3", "title": "List every screen that saves", "state": "done"}],
            says="Edits made offline now merge without losing either side.")
AGENTS = [
    lead,
    Chat(2, "Write tests for merge conflicts", "claude", FABLE, "fieldnotes", "feat/offline-sync", [(2.1, 40), (0.6, 36)], working=("Edit merge.test.ts", 214), by=lead.id, context=96_000, turns=4),
    Chat(3, "Port the importer to Swift", "codex", GPT, "fieldnotes", "feat/importer", [(5.2, 55), (1.6, 42)], by=lead.id, context=151_000, window=828_400, turns=5, limits=[{"id": "weekly", "usedPercent": 12, "resetsAt": ms(NOW + 5 * DAY)}]),
    Chat(4, "Calibrate the level sensor", "claude", MYTHOS, "tidepool", "fix/level-drift", [(98, 120), (53, 160), (29, 170), (8, 85), (2.4, 60)], asks=1, says="May I flash the new build to the board on your desk?", context=640_000, turns=21, effort="xhigh", pulls=["https://github.com/example/tidepool/pull/9"]),
    Chat(5, "Refresh the opening hours page", "claude", OPUS, "bakery-site", "main", [(30, 35), (4.4, 30)], context=58_000, turns=7),
]
OTHERS = [
    Chat(6, "Sort the photo folder by season", "claude", OPUS, "bakery-site", "main", [(120, 50), (100, 40)]),
    Chat(7, "Why does the pump stop early?", "claude", MYTHOS, "tidepool", "main", [(146, 90), (124, 130), (77, 60)]),
    Chat(8, "Draft the spring menu copy", "codex", GPT, "bakery-site", "main", [(54, 45)]),
    Chat(9, "Speed up the first load", "claude", FABLE, "bakery-site", "main", [(150, 80), (126, 60), (101, 95)]),
]


def event(seq, t, update=None, kind="update", **msg):
    body = msg if update is None else {"params": {"update": update}}
    return line({"seq": seq, "at": ms(t), "kind": kind, "msg": body})


def conversation():
    """The chosen session, in cmux's own event format."""
    out, n = [], 0

    def say(update=None, ago=0, **kw):
        nonlocal n
        n += 1
        out.append(event(n, NOW - ago, update, **kw))

    def tool(call, title, command, output, status, ago):
        say({"sessionUpdate": "tool_call", "toolCallId": call, "title": title, "status": "in_progress", "rawInput": {"command": command}}, ago)
        say({"sessionUpdate": "tool_call_update", "toolCallId": call, "status": status, "content": [{"content": {"text": output}}]}, ago - 5)

    say(None, 780, kind="user_message", text="If two devices edit the same note offline, keep both edits. Then run everything.")
    say({"sessionUpdate": "agent_thought_chunk", "messageId": "t1", "content": {"text": "Both edits need a shared starting point. The queue already stores one, so the merge can work line by line."}}, 760)
    say({"sessionUpdate": "agent_message_chunk", "messageId": "a1", "content": {"text": "I'll merge line by line from the last synced version, so **neither edit is lost**. A line both devices changed keeps both, newest first."}}, 740)
    tool("c1", "Edit merge.ts", "", "", "completed", 600)
    tool("c2", "Run the merge tests", "npm test -- merge", "PASS  test/sync/merge.test.ts\n  keeps both edits ......... ok\n  newest line first ........ ok\n\nTests: 12 passed, 12 total\n", "completed", 420)
    say({"sessionUpdate": "agent_message_chunk", "messageId": "a2", "content": {"text": "The merge works. I asked a second agent to write harder conflict tests while I run the full suite."}}, 200)
    say({"sessionUpdate": "tool_call", "toolCallId": "c3", "title": "Run the full test suite", "status": "in_progress", "rawInput": {"command": "npm test"}}, 40)
    say({"sessionUpdate": "tool_call_update", "toolCallId": "c3", "_meta": {"terminal_output_delta": {"data": SUITE}}}, 5)
    return "".join(out)


SUITE = "".join(f"PASS  test/{name}.test.ts ({random.randint(4, 30)} tests)\n" for name in ("notes/list", "notes/edit", "notes/search", "sync/queue", "sync/merge", "sync/retry", "store/migrate")) + "RUNS  test/sync/two-devices.test.ts\n"


def main():
    for project in COMMANDS:
        folder = HOME / "code" / project
        folder.mkdir(parents=True, exist_ok=True)
        if not (folder / ".git").exists():
            subprocess.run(["git", "init", "-q", "-b", next((a.branch for a in AGENTS if a.project == project), "main"), str(folder)], check=True)
            subprocess.run(["git", "-C", str(folder), "remote", "add", "origin", f"https://github.com/example/{project}.git"], check=True)
        for n in range({"fieldnotes": 5, "tidepool": 2}.get(project, 0)):
            (folder / f"edit-{n}.txt").write_text("demo\n")
    for chat in AGENTS + OTHERS:
        chat.write()
    DATA.mkdir(parents=True, exist_ok=True)
    (DATA / "sessions.json").write_text(json.dumps({"sessions": [a.session() for a in AGENTS]}))
    (DATA / "chats.json").write_text(json.dumps({"chats": sorted((c.record() for c in AGENTS + OTHERS), key=lambda c: -c["updatedMs"])}))
    (DATA / "events.jsonl").write_text(conversation())
    (DATA / "snapshot.json").write_text(json.dumps({"workspaces": [{"id": f"ws_{i}", "name": name, "index": i, "extra": {"key": key}} for i, (key, name) in enumerate([("fieldnotes", "Notes app"), ("tidepool", "Tide pool"), ("bakery-site", "Bakery site")])], "screens": [], "panes": [], "tabs": []}))
    (DATA / "closed.json").write_text(json.dumps([{"closed_at_ms": str(ms(NOW - 3.6 * HOUR)), "members": [{"agent_session": {"harness": "claude", "session": AGENTS[4].id}}]}]))

    def pull(repo, number, title, state, branch, hours, draft=False):
        return {"number": number, "title": title, "state": state, "isDraft": draft, "url": f"https://github.com/example/{repo}/pull/{number}", "headRefName": branch, "createdAt": iso(NOW - hours * HOUR - DAY).replace(".000", ""), "updatedAt": iso(NOW - hours * HOUR).replace(".000", "")}

    pulls = {
        "fieldnotes": [pull("fieldnotes", 42, "Keep edits made offline", "OPEN", "feat/offline-sync", 0.4), pull("fieldnotes", 41, "Import notes from Markdown", "OPEN", "feat/importer", 5, True), pull("fieldnotes", 39, "Faster search in long notes", "MERGED", "feat/search", 30)],
        "tidepool": [pull("tidepool", 9, "Correct the level sensor's drift", "OPEN", "fix/level-drift", 2), pull("tidepool", 8, "Try a second pump", "CLOSED", "feat/two-pumps", 52)],
        "bakery-site": [pull("bakery-site", 17, "New opening hours page", "MERGED", "hours", 4)],
    }
    for repo, list_ in pulls.items():
        (DATA / f"pulls-{repo}.json").write_text(json.dumps(list_))
    gh = WORLD / "gh"
    gh.write_text("""#!/bin/sh
# Stands in for GitHub's gh: `gh pr list -R example/NAME ...` answers from an invented file.
cat "$(cd "$(dirname "$0")" && pwd)/data/pulls-$(basename "$4").json"
""")
    gh.chmod(0o755)

    # Files it made, and the command that made them.
    made = NOW - 420
    def dot(x, y):
        return bytes([40 + x // 2, 120 + y // 3, 210]) if (x // 24 + y // 24) % 2 else bytes([235, 240, 250])
    raw = b"".join(b"\0" + b"".join(dot(x, y) for x in range(320)) for y in range(200))
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    files = {
        "merge-diagram.png": b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 320, 200, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""),
        "sync-timings.csv": b"edits,milliseconds\n" + b"".join(f"{n * 10},{n * 3 + 4}\n".encode() for n in range(1, 60)), "conflicts.json": b'{"kept": 41, "dropped": 0}', "stand.stl": b"\0" * 84, "walkthrough.mp4": b"\0" * 4_200_000, "release-notes.md": b"# 2.3\n\nEdits made offline are kept.\n"}
    (lead.folder / "out").mkdir(exist_ok=True)
    for name, body in files.items():
        (lead.folder / "out" / name).write_bytes(body)
        os.utime(lead.folder / "out" / name, (made, made))
    with lead.path.open("a") as f:
        f.write(line({"type": "assistant", "timestamp": iso(made - 20), "message": {"model": lead.model, "id": "msg_files", "role": "assistant", "content": [{"type": "tool_use", "id": "call_files", "name": "Bash", "input": {"command": "node tools/report.mjs --out out", "description": "Write the sync report"}}], "usage": {"output_tokens": 900}}}))
        f.write(line({"type": "user", "timestamp": iso(made + 5), "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "call_files", "content": "".join(f"wrote out/{n}\n" for n in files)}]}}))

    # A command that is running now, in the kind of file a running command writes to.
    call = {"type": "call-started", "timestamp": iso(NOW), "toolUseId": "call_live", "name": "Bash", "input": {"command": "npm test", "description": "Run the full test suite"}}
    with lead.path.open("a") as f:
        f.write(line(call))
    tasks = TEMP / f"claude-{os.getuid()}" / lead.slug / lead.agent / "tasks"
    tasks.mkdir(parents=True, exist_ok=True)
    (tasks / "live.output").write_text("\n> fieldnotes@2.3.0 test\n> vitest run\n\n" + SUITE)

    # Processor, memory and log rate for the last days.
    rows, cpu, memory = [], 22.0, 41.0
    for k in range(int(4 * DAY / 60)):
        t = NOW - 4 * DAY + k * 60
        busy = any(s <= t <= s + m * 60 for a in AGENTS for s, m in a.bursts)
        cpu += ((46 if busy else 12) - cpu) * 0.08 + random.uniform(-4, 4)
        memory += ((58 if busy else 38) - memory) * 0.02 + random.uniform(-0.8, 0.8)
        rows.append(f"{int(t)},{max(2, min(96, cpu)):.0f},{max(20, min(90, memory)):.0f},{random.randint(20, 160) if busy else 0}\n")
    store = HOME / "Library/Application Support/InfoWindow"
    store.mkdir(parents=True, exist_ok=True)
    (store / "samples.csv").write_text("".join(rows))
    (store / "place.json").write_text(json.dumps({"name": "Athens", "latitude": 37.98, "longitude": 23.73}))

    stub = WORLD / "cmux"
    stub.write_text('''#!/bin/sh
# Stands in for the cmux command: answers the questions the Info window asks, from invented files.
DATA=$(cd "$(dirname "$0")" && pwd)/data
case "$*" in
  "acp ls --json") cat "$DATA/sessions.json" ;;
  "acp chats list"*) cat "$DATA/chats.json" ;;
  "agents snapshot") cat "$DATA/snapshot.json" ;;
  "closed list --json") cat "$DATA/closed.json" ;;
  *--since*) ;;
  "acp session tail"*) cat "$DATA/events.jsonl" ;;
  *) exit 1 ;;
esac
''')
    stub.chmod(0o755)


main()

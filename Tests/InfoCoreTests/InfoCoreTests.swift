// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import InfoCore

@Test func modelsAreFixedSeries() {
    #expect(["claude-opus-5-6", "claude-mythos-5-2", "claude-fable-5-2", "gpt-6.3-astra", nil].map { Family(model: $0) } == [.opus, .mythos, .fable, .gpt, .other])
    #expect(Rules.model("claude-opus-5-6") == "Opus 5.6")
}
@Test func terminalCodesGoLinesStay() {
    #expect(Rules.log("\u{1B}[32mok\u{1B}[0m\n10%\r50%\r100%\ndone\r\n") == "ok\n100%\ndone\n")
    #expect(Rules.line("**Bold** `x`\n next") == "Bold x next")
}
@Test func credentialsAreHidden() {
    let fake = "ghp_" + String(repeating: "a1B2", count: 9)
    #expect(!Rules.mask("push \(fake)").contains(fake))
    #expect(!Rules.mask("API_KEY=abcdef1234567890").contains("abcdef1234567890"))
    #expect(!Rules.mask("Authorization: Bearer abcdefghijklmnop").contains("abcdefghijklmnop"))
    #expect(Rules.mask("tokens: 12 passed in 3s") == "tokens: 12 passed in 3s")
}
@Test func aFileGoesToTheCommandStartedJustBeforeIt() {
    let t = Date(timeIntervalSince1970: 1000), calls = [0.0, 4, 8].map { Rules.Call(id: "\(Int($0))", at: t + $0) }
    #expect(Rules.match(calls, born: t + 4.1, used: [])?.id == "4")
    #expect(Rules.match(calls, born: t + 4.1, used: ["4"])?.id == "0")
    #expect(Rules.match(calls, born: t + 60, used: []) == nil)
}
@Test func redirectsAndExitCodes() {
    #expect(Rules.redirects("make > /tmp/b/green.log 2>&1; x | tee -a /private/tmp/o.txt; y 2>/dev/null") == ["/tmp/b/green.log", "/private/tmp/o.txt"])
    #expect(Rules.exitCode("a\n\n[exited with code 143]\n") == 143)
    #expect(Rules.exitCode("running") == nil)
}
@Test func wordsAndNumbers() {
    #expect(Rules.step("mcp__claude_ai_Google_Drive__search_files") == "Using Google Drive")
    #expect([950, 12_500, 80_980, 2_000_000].map(Rules.compact) == ["950", "12.5K", "81K", "2M"])
    #expect(Rules.tick(80_980) == 25_000)
    #expect(Parse.git("# branch.head main\n# branch.ab +2 -1\n1 .M x\n? y\n") == Git(branch: "main", changed: 2, ahead: 2, behind: 1))
}
@Test func followsACommandUntilItsFileIsRemoved() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    let tasks = "\(root)/claude-\(getuid())/-x/agent/tasks", path = tasks + "/b1.output"
    try FileManager.default.createDirectory(atPath: tasks, withIntermediateDirectories: true)
    try "one\n".write(toFile: path, atomically: false, encoding: .utf8)
    let reader = LogReader(root: root)
    let first = await reader.scan()
    #expect(first.map(\.state) == [.running] && first.map(\.lines) == [1])
    let file = try #require(FileHandle(forWritingAtPath: path)); try file.seekToEnd(); try file.write(contentsOf: Data("two\n".utf8)); try file.close()
    _ = await reader.scan()
    #expect(await reader.text(first[0].id) == "one\ntwo\n")
    try FileManager.default.removeItem(atPath: path)
    #expect(await reader.scan().map(\.state) == [.finished])
    #expect(await reader.text(first[0].id) == "one\ntwo\n")
}

@Test func oneReaderForEveryHarness() {
    func line(_ seq: Int, _ update: String, sub: String = "") -> String { #"{"seq":\#(seq),"at":1798731653295,"kind":"x","msg":{"params":{\#(sub)"update":\#(update)}}}"# }
    var r = EventReader()
    r.feed([
        #"{"seq":1,"at":1798731653286,"kind":"user_message","msg":{"text":"Run it"}}"#,
        line(2, #"{"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"text":"I will "}}"#),
        line(3, #"{"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"text":"run it."}}"#),
        line(4, #"{"sessionUpdate":"tool_call","toolCallId":"t","title":"shell","status":"in_progress","rawInput":{"command":"make"}}"#),
        line(5, #"{"sessionUpdate":"tool_call_update","toolCallId":"t","_meta":{"terminal_output_delta":{"data":"one\n"}}}"#),
        line(6, #"{"sessionUpdate":"tool_call_update","toolCallId":"t","_meta":{"terminal_output_delta":{"data":"two\n"}}}"#),
        line(7, #"{"sessionUpdate":"agent_message_chunk","messageId":"s","content":{"text":"from a subagent"}}"#, sub: #""_meta":{"acpmux":{"subagent":"a/toolu_1"}},"#),
    ].joined(separator: "\n"))
    #expect(r.entries.map(\.kind) == [.person, .agent, .tool])
    #expect(r.entries[1].text == "I will run it.")
    #expect(r.entries[2].output == "one\ntwo\n" && r.entries[2].isRunning && r.entries[2].command == "make")
    r.feed(line(8, #"{"sessionUpdate":"tool_call_update","toolCallId":"t","status":"completed","content":[{"content":{"text":"one\ntwo\nthree\n"}}]}"#))
    #expect(r.entries[2].output == "one\ntwo\nthree\n" && !r.entries[2].isRunning)
    r.feed(line(3, #"{"sessionUpdate":"agent_message_chunk","messageId":"m","content":{"text":"again"}}"#))
    #expect(r.entries[1].text == "I will run it.")
}
@Test func theTreeShowsWhoStartedWhom() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func agent(_ id: String, _ state: Agent.State = .idle, by: String? = nil, fork: String? = nil, days: Double = 0, subs: [Sub] = []) -> Agent {
        Agent(id: id, agent: id, title: id, state: state, model: nil, effort: nil, folder: "", branch: nil, step: "", since: nil, updated: now - days * 86400, last: "", startedBy: by, forkedFrom: fork, subs: subs)
    }
    let list = [agent("old", days: 9), agent("lead", days: 5), agent("child", .working, by: "lead", subs: [Sub(id: "child/1", title: "s", state: "running"), Sub(id: "child/2", title: "d", state: "done")]), agent("copy", fork: "solo"), agent("solo"), agent("a", by: "b"), agent("b", by: "a")]
    func keep(_ a: Agent) -> Bool { a.state != .idle || now.timeIntervalSince(a.updated) < 2 * 86400 }
    let rows = Tree.rows(list, closed: [], finished: [], keep: keep)
    #expect(rows.prefix(4).map(\.id) == ["lead", "child", "child/1", "child/more"])
    #expect(rows.prefix(4).map(\.depth) == [0, 1, 2, 2])
    #expect(!rows.contains { $0.id == "old" })
    #expect(rows.first { $0.id == "copy" }.map { $0.fork && $0.depth == 1 } == true)
    #expect(Set(rows.map(\.id)).count == rows.count && rows.contains { $0.id == "a" } && rows.contains { $0.id == "b" })
    #expect(Tree.rows(list, closed: ["lead"], finished: [], keep: keep).contains { $0.id == "child" } == false)
}
@Test func namesPeopleUse() {
    #expect(Rules.model("gpt-6.3-astra") == "GPT 6.3 Astra")
    #expect(Rules.model("opencode/crux-alpha-free") == "Crux Alpha Free")
    #expect(Rules.harness("open-code") == "OpenCode")
}

@Test func aSelectionReachingNowStaysLive() {
    let now = Date(timeIntervalSince1970: 1_000_000), day = (from: now - 86400, to: now)
    #expect(Period.picked(now - 7200, now - 60, in: day, now: now) == .live(7200))
    #expect(Period.picked(now - 3600, now - 7200, in: day, now: now) == .fixed(now - 7200, now - 3600))
    #expect(Period.picked(now - 999_999, now - 80_000, in: day, now: now) == .fixed(now - 86400, now - 80_000))
    let past = (from: now - 90_000, to: now - 50_000)
    #expect(!Period.picked(now - 60_000, now, in: past, now: now).isLive)
}
@Test func activityIsCountedOncePerMessage() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func row(_ id: String, _ time: String, _ tokens: Int) -> String { #"{"type":"assistant","message":{"model":"claude-opus-5-6","id":"msg_\#(id)","usage":{"output_tokens":\#(tokens)}},"timestamp":"2026-12-31T\#(time).000Z"}"# + "\n" }
    let a = folder.appendingPathComponent("a.jsonl").path, b = folder.appendingPathComponent("b.jsonl").path
    try (row("1", "10:00:00", 5) + row("1", "10:00:01", 5) + row("2", "10:03:00", 7)).write(toFile: a, atomically: true, encoding: .utf8)
    try (row("1", "10:00:00", 5) + row("3", "11:00:00", 9)).write(toFile: b, atomically: true, encoding: .utf8)
    let index = ActivityIndex(), sources = [a, b].map { ActivityIndex.Source(chat: ($0 as NSString).lastPathComponent, path: $0, codex: false) }
    #expect(await index.read(sources)); #expect(await !index.read(sources))
    let noon = try #require(Bytes.seconds("2026-12-31T12:00:00.000Z")), to = Date(timeIntervalSince1970: noon)
    #expect(noon == 1_798_718_400)
    let d = await index.digest(from: to - 7200, to: to, columns: 30, stripFrom: to - 7200, stripTo: to, stripCount: 2)
    #expect(d.columns.map(\.total).reduce(0, +) == 21)
    #expect(d.bars["a.jsonl"]?.count == 1 && d.minutes["a.jsonl"] == 2 && d.strip == [1, 1])
}
@Test func pastCommandsComeFromTheRecord() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    try [#"{"type":"assistant","timestamp":"2026-12-31T10:00:00.000Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"make","description":"Build it"}}]}}"#,
         #"{"type":"user","timestamp":"2026-12-31T10:00:30.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok\nfine\n"}]}}"#,
         #"{"type":"assistant","timestamp":"2026-12-31T15:00:00.000Z","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"later"}}]}}"#].joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    let ten = Date(timeIntervalSince1970: 1_798_711_200), found = Transcript.commands(path, chat: "c", codex: false, from: ten - 60, to: ten + 3600)
    #expect(found.map(\.stream.name) == ["Build it"] && found.map(\.output) == ["ok\nfine\n"])
    #expect(found.first.map { $0.stream.last.timeIntervalSince($0.stream.started) } == 30)
}

@Test func longOutputIsCleanedQuickly() {
    let run = String(repeating: "aB3_", count: 100_000), start = Date()
    #expect(Rules.mask(Rules.log(run)) == run)
    #expect(Date().timeIntervalSince(start) < 1)
    #expect(!Rules.mask("GITHUB_TOKEN: abcdef1234567890").contains("abcdef1234567890"))
    #expect([1440, 90, 60, 3000].map { Rules.span(Double($0) * 60) } == ["24 h", "1 h 30 min", "1 h", "2 d 2 h"])
}

@Test func codexCommandsReadAsCommands() {
    #expect(Transcript.shell(#"text(await tools.exec_command({cmd:"echo \"hi\"; ls",yield_time_ms:15000}))"#) == #"echo "hi"; ls"#)
    #expect(Transcript.printed("Script completed\n{\"chunk_id\":\"9\",\"output\":\"tick 1\\ntick 2\\n\"}") == "tick 1\ntick 2\n")
    #expect(Transcript.name("exec", "# setup\nmake all") == "make all")
    #expect(Transcript.name("Build it", "make all") == "Build it")
}

@Test func setupTextIsNotConversation() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    try #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"<system-reminder>\\nsetup\\n</system-reminder>"},{"type":"text","text":"Hello"}]}}"#.appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    #expect(Transcript.claude(path).map(\.text) == ["Hello"] && Transcript.claude(path).map(\.kind) == [.person])
}

@Test func agentsGroupByWorkspace() throws {
    let snapshot = #"{"workspaces":[{"id":"ws_1","name":"Notes","index":0,"extra":{"key":"k1"}},{"id":"ws_2","name":"Site","index":1,"extra":{"key":"k2"}}],"screens":[{"id":"s1","workspace_id":"ws_2"}],"panes":[{"id":"p1","screen_id":"s1"}],"tabs":[{"id":"t","pane_id":"p1","agent_session":"moved"}]}"#
    let (places, shown) = try #require(Parse.places(Data(snapshot.utf8)))
    #expect(places.map(\.name) == ["Notes", "Site"] && shown == ["moved": "k2"])
    func agent(_ id: String, _ state: Agent.State = .idle, by: String? = nil, place: String? = nil) -> Agent { Agent(id: id, agent: id, title: id, state: state, model: nil, effort: nil, folder: "", branch: nil, step: "", since: nil, updated: Date(), last: "", startedBy: by, place: place) }
    let list = [agent("lead", place: "k1"), agent("child", .working, by: "lead", place: "k2"), agent("moved", place: "k1"), agent("gone", place: "k9")]
    let homes = Tree.homes(list, places: places, shown: shown)
    #expect(homes == ["lead": "k1", "child": "k1", "moved": "k2", "gone": ""])
    let rows = Tree.grouped(list, places: places, homes: homes, closed: [], finished: []) { _ in true }
    #expect(places.map(\.ref) == ["ws_1", "ws_2"])
    #expect(rows.map(\.id) == ["place/k1", "lead", "child", "place/k2", "moved", "place/", "gone"])
    #expect(Tree.grouped(list, places: places, homes: homes, closed: ["place/k1"], finished: []) { _ in true }.map(\.id).prefix(2) == ["place/k1", "place/k2"])
}
@Test func pullRequestsHaveAState() throws {
    let json = #"[{"number":7,"title":"Add sync","state":"OPEN","isDraft":true,"url":"https://github.com/o/r/pull/7","headRefName":"feat/sync","createdAt":"2026-12-31T10:00:00Z","updatedAt":"2026-12-31T11:00:00Z"},{"number":6,"title":"Fix","state":"MERGED","isDraft":false,"url":"https://github.com/o/r/pull/6"}]"#
    let list = try #require(Pull.list(Data(json.utf8)))
    #expect(list.map(\.state) == [.draft, .merged] && list[0].name == "r #7" && list[0].branch == "feat/sync")
    #expect(Pull(link: "https://example.com/o/r/pull/7") == nil)
    #expect(["git@github.com:o/r.git", "https://github.com/o/r", "ssh://git@github.com/o/r.git"].map(Pull.repo(remote:)) == ["o/r", "o/r", "o/r"])
    #expect(Pull.repo(remote: "git@gitlab.com:o/r.git") == nil)
}
@Test func entriesBecomeBeats() {
    var e = Entry(id: "t", kind: .tool, title: "Run the tests", command: "make test", status: "failed", at: Date(timeIntervalSince1970: 5)); e.sort = "execute"
    let b = Beat(e, chat: "c")
    #expect(b?.kind == .command && b?.failed == true && b?.text == "Run the tests")
    #expect(Beat(Entry(id: "a", kind: .agent, text: "**Done**", at: Date()), chat: "c")?.text == "Done")
    #expect(Beat.sort(tool: "Grep") == "search")
}
@Test func graphsCanShowSomeChatsOnly() async throws {
    let index = ActivityIndex(), now = Date(timeIntervalSince1970: 1_000_000)
    await index.set(ledger: ["a", "b"].map { Turn(id: $0, start: now - 600, end: now - 300, family: .opus, tools: 1, tokens: 10) })
    let d = await index.digest(from: now - 3600, to: now, columns: 10, stripFrom: now - 3600, stripTo: now, stripCount: 4, only: ["a"])
    #expect(Set(d.bars.keys) == ["a"] && Set(d.minutes.keys) == ["a", "b"] && d.columns.map(\.total).reduce(0, +) == 10)
}

@Test func onlyWhatRunsCounts() {
    #expect(Mark.kinds("git -C app add -A && git -C app -c user.name=x commit -m 'ready'") == [.commit])
    #expect(Mark.kinds("echo 'run git commit then npm publish'; grep -rn 'gh pr create' .") == [])
    #expect(Mark.kinds("cat > notes.md <<'E'\ngit commit\nnpm publish\nE\ngit push origin main") == [.push])
    #expect(Mark.kinds("gh pr create --title 'Add sync' && gh pr merge 7 --squash") == [.pull, .merge])
    #expect(Mark.kinds("npx wrangler pages deploy dist") == [.publish] && Mark.kinds("npm publish --dry-run") == [] && Mark.kinds("./deploy.sh") == [.publish])
}
@Test func toolsInUse() {
    #expect(Shell.programs("cd app && FOO=1 npm test 2>&1 | tail -5; /usr/bin/python3 -I x.py; git status") == ["npm", "python3", "git"])
    func entry(_ tool: String, _ command: String = "", detail: String = "") -> Entry { var e = Entry(id: "1", kind: .tool, command: command, at: Date()); e.tool = tool; e.detail = detail; return e }
    #expect(ToolUse.uses(entry("mcp__claude_ai_Google_Drive__search_files"), chat: "c").map(\.name) == ["Google Drive"])
    #expect(ToolUse.uses(entry("Skill", detail: "cmux:agents"), chat: "c").map { [$0.name, $0.detail] } == [["cmux", "agents"]])
    #expect(ToolUse.uses(entry("Bash", "git push"), chat: "c").map(\.id) == ["local/git"])
    #expect(ToolUse.uses(entry("mcp__d5ff5079-8e4f-4819-8bce-fc59d9697fdf__run"), chat: "c").map(\.name) == ["Unnamed server"])
    #expect(Shell.programs("Caches One; swiftc a.swift; python3.12 x; home.css") == ["swiftc", "python3.12"])
    #expect(Shell.programs("const a = await load('x'); console.log(a)") == [] && Shell.programs("node -e 'console.log(1)'") == ["node"])
}

@Test func pullRequestsAnAgentWorkedOn() {
    #expect(Pull.touched("gh pr create -t x", output: "https://github.com/o/r/pull/9\n", repo: "o/r") == ["https://github.com/o/r/pull/9"])
    #expect(Pull.touched("gh pr merge 7 --squash; gh pr close 8 -R a/b", output: "", repo: "o/r") == ["https://github.com/o/r/pull/7", "https://github.com/a/b/pull/8"])
    #expect(Pull.touched("gh pr list; gh pr view 5", output: "https://github.com/o/r/pull/5", repo: "o/r") == [])
}
@Test func repliesReadAsWords() {
    #expect(Rules.prose("Done.\n```html\n<style>a{b:c}</style><h4>What &amp; why</h4>\n<p>Two <b>parts</b></p>\n```\nEnd") == "Done.\nWhat & why\nTwo parts\nEnd")
    #expect(Rules.prose("```swift\nlet a = 1\n```") == "let a = 1")
}

@Test func filesASessionMade() throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString).path
    try FileManager.default.createDirectory(atPath: folder + "/out", withIntermediateDirectories: true)
    try "x".write(toFile: folder + "/out/render.png", atomically: true, encoding: .utf8); try "a,b".write(toFile: folder + "/old.csv", atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date() - 9999, .creationDate: Date() - 9999], ofItemAtPath: folder + "/old.csv")
    var e = Entry(id: "1", kind: .tool, command: "blender -o out/render.png && cat old.csv missing.stl", at: Date() - 1); e.end = Date()
    #expect(MadeFile.made([e], chat: "c", folder: folder).map(\.name) == ["render.png"])
    #expect(MadeFile.kind("a.3MF") == .model && MadeFile.kind("a.unknown") == nil)
}
@Test func theSunStandsWhereItShould() throws {
    let noon = Date(timeIntervalSince1970: 1_798_799_310) // 1 January 2027, 10:28 UTC: solar noon in Athens, where 90 - latitude - 23 = 29 degrees
    let day = Sun.position(noon, latitude: 37.98, longitude: 23.73), night = Sun.position(noon + 43_200, latitude: 37.98, longitude: 23.73)
    #expect(abs(day.height - 29) < 0.5 && abs(day.heading - 180) < 1.5 && night.height < -60)
    let city = try #require(Spot.guess("Europe/Athens", table: "GR\t+3758+02343\tEurope/Athens"))
    #expect(city.name == "Athens" && abs(city.latitude - 37.97) < 0.01 && abs(city.longitude - 23.72) < 0.01)
}
@Test func theStoryAndTheUnits() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Athens")!
    var f = Story.Facts(); f.place = "Athens"; f.sun = (28.4, 140); f.working = ["Sync", "Tests"]; f.waiting = ["Sensor"]; f.commands = 1200; f.logs = 1; f.cpu = 34.2; f.memory = "24 GB of 64 GB"
    #expect(Story.tell(now: Date(timeIntervalSince1970: 1_798_790_340), f, calendar: c) == "It is 9:59 in the morning on Friday, 1 January 2027. You are in Athens. The sun is up, 28 degrees above the horizon in the south-east, so it is bright outside. 2 agents are working, on “Sync” and “Tests”. “Sensor” is waiting for you. They ran 1,200 commands in this period, and one is running now. The processor is 34% busy and 24 GB of 64 GB of memory is in use.")
    #expect([512.0, 1536, 5_368_709_120].map(Rules.bytes) == ["512 B", "1.5 KB", "5.0 GB"])
}

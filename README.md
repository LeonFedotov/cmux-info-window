# Info window for cmux

See what every coding agent on your Mac is doing, and what it did, in one [cmux](https://github.com/manaflow-ai/cmux) tab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/overview-dark.png">
  <img src="docs/overview-light.png" alt="The Info window: a tree of agents on the left, a timeline and a token graph on the right, live command logs below, and usage limits beside them.">
</picture>

When several agents work at once, the questions are always the same. Which one needs me? What is that one running? Who started this? What happened last night? The Info window answers them on one screen, and it only watches: it never types into a session.

> [!IMPORTANT]
> This is the `explore` branch: a pre-release for trying ideas. It changes often and can break.

> [!NOTE]
> This is an independent project, not made or endorsed by the cmux team. The projects, agents and logs in the pictures are invented.

## What it shows

- **Agents by workspace, as a tree.** Who started whom, with subagents and forks. Each has its model, effort, project, branch, uncommitted changes and how full its context is. Agents that wait for you come first.
- **Live command logs.** The output of the commands your agents run, as it is printed, each named by what it is for.
- **The last ten hours in detail.** When sessions started and closed, and every commit, pull request, merge and publish, with the tools used between them.
- **Graphs.** Who worked when and tokens written by model, on one time axis, and processor, memory and log rate.
- **Pull requests** of the repositories your agents work in: open, draft, merged or closed.
- **Tools.** The MCP servers, plugins, skills and programs in use. Click one to see where.
- **Files made.** Pictures, video, tables, data, 3D models and drawings your agents created. Hover for a quick look; click to open one in a pane on the right; right-click for your editor, Finder or a copy.
- **Usage** by model, and your accounts' limits.
- **History.** Every past chat on the Mac, with search.

Choose an agent or a workspace, and all of it shows only that. Right-click one to rename it. The panels scroll sideways when they don't fit.

**In words** says the whole state in plain sentences instead, for when you have lost track of the day, the place and the work. Behind it, and behind the clock, is the sky outside: the sun stands where it really is. The place comes from your time zone; to correct it, write `{"name": "Athens", "latitude": 37.98, "longitude": 23.73}` to `~/Library/Application Support/InfoWindow/place.json`.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/words-dark.png">
  <img src="docs/words-light.png" alt="The top bar in words, over a daytime sky: the time, the place, where the sun is, which agents work and wait, and how busy the Mac is.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/workspace-dark.png">
  <img src="docs/workspace-light.png" alt="A chosen workspace: its three agents, their last ten hours with commits marked, their tokens, commands, pull requests, tools and usage.">
</picture>

It fills a second screen or fits a narrow split.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/narrow-dark.png">
    <img src="docs/narrow-light.png" width="300" alt="The same view in a narrow pane, stacked in one column.">
  </picture>
</p>

### See it move

**Motion** draws the same work as a living picture. Each workspace is an island and each agent a body in the colour of its model; the ring around it shows how full its context is. A prompt flies in from you, a reply floats up, a running command circles its agent until it ends green or red, and an agent that waits for you pulses. Nothing moves that did not happen. When all is quiet, or when you choose a period in the past, it replays what was done.

<p align="center"><img src="docs/motion.gif" width="800" alt="Agents drawn as glowing bodies on round islands, with commands circling them and short messages rising from them."></p>

### Watch a session without joining it

Choose an agent to see its facts and follow what it says and does. Watching is read-only: nothing is sent to the agent. **Open chat** shows the real chat in cmux.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/session-dark.png">
  <img src="docs/session-light.png" alt="A chosen agent: its model, project, who started it and its context, above a live, read-only view of the conversation.">
</picture>

### Go back in time

Drag across the history strip, or across any graph, to choose a period. Agents, graphs, logs and the chosen session all follow it. A period that reaches now stays live and keeps sliding.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/past-dark.png">
  <img src="docs/past-light.png" alt="A period from the day before is chosen: the agents that were active then, their timeline, tokens per 15 minutes, and the commands they ran.">
</picture>

Finished commands delete their log files, so past ones are rebuilt from the chats' own records.

## Install

You need macOS 14 or later, Swift 6 (Xcode 16 or its command line tools) and a cmux that can show helper apps in a tab (`cmux helper --help` works).

```sh
git clone https://github.com/LeonFedotov/cmux-info-window.git
cd cmux-info-window
./build.sh
cmux helper open "$PWD/InfoWindow.app"
```

`build.sh` downloads the pane SDK that matches your cmux, builds the app and signs it for this Mac. The first time, cmux shows a card that asks whether to add the app: click **Add**.

To open it later, choose **Open Helper…** in the Command Palette, or bind a key in `~/.config/cmux-next/keybindings.json`:

```json
[
  {
    "key": "cmd+shift+i",
    "command": "helper.openNamed",
    "args": { "helper": "local:/full/path/to/cmux-info-window/InfoWindow.app", "focus": true }
  }
]
```

For a window of its own, right-click the tab and choose **Move Tab to New Window**.

**After an update**, run `./build.sh` again, then `cmux helper reload "$PWD/InfoWindow.app"`. cmux shows a new build as a preview with no access until you click **Use This Build** on it. A cmux update can also need a rebuild.

## What it reads, and what it doesn't do

```mermaid
flowchart LR
    subgraph mac["Your Mac"]
        cmux["cmux: agents, chats, session events"]
        records["Chat records of Claude Code, Codex and OpenCode"]
        temp["Output files of running commands"]
        git["git status of agents' folders"]
    end
    gh["GitHub, through gh: pull requests"] --> core
    cmux --> core["InfoCore: reads, matches, hides credentials"]
    records --> core
    temp --> core
    git --> core
    core --> pane["The pane"]
    core -.->|"processor, memory and log rate"| file["samples.csv"]
```

- **Your work stays on your Mac.** The one thing the app asks the network is the state of pull requests, through your own signed-in `gh` command, for the repositories your agents work in. Without `gh` it asks nothing. (`build.sh` fetches the SDK.)
- **It can ask cmux for the `control` level.** That level could type into terminals. The app uses it only from your own clicks: to open a preview beside itself, and to rename a session or workspace. Everything else works with `see`. If it has only that, it asks for more the first time you click one of those, on cmux's own card. To use the app without those, set `ACCESS=see` in `build.sh`.
- **It does read your chats.** That is how it names commands and shows past ones, so treat the pane like the chats themselves, above all on a shared screen.
- **It hides what looks like a password, key or token** in logs. That is a guard, not a guarantee.
- **It writes one file of its own**, `~/Library/Application Support/InfoWindow/samples.csv`: processor, memory and log rate for 30 days. Nothing else on a Mac keeps those.

## Which tools it understands

| Tool | Agents and sessions | Command output | Past chats not run by cmux |
|---|---|---|---|
| Claude Code | Yes | Live | Yes |
| Codex | Yes | Live | Yes |
| OpenCode | Yes | When the command ends | Yes |
| Others that run in a cmux chat, such as Ollama | Through cmux's shared event format; little tested | Depends on the tool | No |

Each agent gets a letter badge for the maker of its model. Logos are their owners' trademarks, so none are included. To use ones you have the right to, put SVG files such as `claude.svg`, `openai.svg` or `ollama.svg` in `~/Library/Application Support/InfoWindow/marks`.

## How it works

It is a small native Mac app. cmux starts it when its tab opens, draws it inside the tab, and ends it when the tab closes. There is no server.

| Part | What it does |
|---|---|
| `Sources/InfoCore/Logs.swift` | Follows the files that running commands write to, and matches each to its command |
| `Sources/InfoCore/Activity.swift` | Indexes who worked in which minute, and holds the rules for periods |
| `Sources/InfoCore/Stream.swift` | One reader for every tool's session events, past chats, and the tree of who started whom |
| `Sources/InfoCore/Tools.swift` | Reads commands for the programs they run, and for commits, pull requests and publishes |
| `Sources/InfoCore/Places.swift` | Workspaces, pull requests, and the events that Motion draws |
| `Sources/InfoCore/Rules.swift` | Names, numbers, and hiding credentials |
| `Sources/InfoWindow` | The pane, in SwiftUI |

Chat records can grow past a gigabyte, so the index scans their bytes for a few fields instead of decoding every line, then reads only what was added.

The chart colours were checked for colour blindness and contrast in light and dark, and every chart has a table view.

### Work on it

```sh
swift test            # the reading half; needs no cmux
demo/picture.sh       # draws the pictures above from an invented world, after ./build.sh
```

`demo/make_world.py` writes that world: made-up agents, chats and logs in the real formats, and a stand-in `cmux` command. Use it for pictures in issues and pull requests, so nobody's real work ends up in them.

## Viewers

cmux shows pictures, video, sound, PDF, pages and text by itself. The rest opens in a self-contained page built from [Tabulator](https://tabulator.info) and [Papa Parse](https://www.papaparse.com) (CSV, TSV), [vanilla-jsoneditor](https://github.com/josdejong/svelte-jsoneditor) and [bson](https://github.com/mongodb/js-bson) (JSON, JSON Lines, BSON), [three.js](https://threejs.org) (STL, 3MF) and [dxf-viewer](https://github.com/vagran/dxf-viewer) (DXF). Such a page holds the file and may load nothing else. `npm ci && npm run build` in `Viewers` makes them again from their published packages. The licence of every package inside is in [`Viewers/LICENCES.txt`](Viewers/LICENCES.txt).

## Limits

- Built and used on one Mac, with a nightly build of cmux 2.0. The records it reads belong to other tools and can change without notice.
- A file counts as made by a session when a command named it and it changed at that moment, so some are missed.
- A publish is recognised by its command (`npm publish`, `wrangler deploy`, `deploy.sh` and the like), so one done another way is missed.
- Motion draws up to 24 pictures a second and uses a quarter of a processor core while it is open.
- Short commands can finish before the pane sees them live. They show up later, from the chat's record.
- Each time you open it you get another tab; cmux does not reuse one that is open.

## Licence

[GPL-3.0-or-later](LICENSE), because it links to cmux's pane SDK, which is under that licence. Product names belong to their owners.

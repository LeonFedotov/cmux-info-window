# Info window for cmux

See what every coding agent on your Mac is doing, and what it did, in one [cmux](https://github.com/manaflow-ai/cmux) tab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/overview-dark.png">
  <img src="docs/overview-light.png" alt="The Info window: a tree of agents on the left, a timeline and a token graph on the right, live command logs below, and usage limits beside them.">
</picture>

When several agents work at once, the questions are always the same. Which one needs me? What is that one running? Who started this? What happened last night? The Info window answers them on one screen, and it reads quietly: it never types into a session or changes one.

> [!NOTE]
> This is an independent project, not made or endorsed by the cmux team. The projects, agents and logs in the pictures are invented.

## What it shows

- **Agents as a tree.** Who started whom, with subagents and forks. Each has its model, effort, project, branch, uncommitted changes and how full its context is. Agents that wait for you come first.
- **Live command logs.** The output of the commands your agents run, as it is printed, each named by what it is for.
- **Graphs.** Who worked when, tokens written by model, and processor, memory and log rate.
- **History.** Every past chat on the Mac, with search.
- **Usage limits and pull requests** from your recent chats.

It fills a second screen or fits a narrow split.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/narrow-dark.png">
    <img src="docs/narrow-light.png" width="300" alt="The same view in a narrow pane, stacked in one column.">
  </picture>
</p>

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
    cmux --> core["InfoCore: reads, matches, hides credentials"]
    records --> core
    temp --> core
    git --> core
    core --> pane["The pane"]
    core -.->|"processor, memory and log rate"| file["samples.csv"]
```

- **It stays on your Mac.** The app makes no network requests. (`build.sh` does, to fetch the SDK.)
- **It asks cmux for the `see` level only**, which cannot type into terminals or chats or change anything.
- **It does read your chats.** That is how it names commands and shows past ones, so treat the pane like the chats themselves, above all on a shared screen.
- **It hides what looks like a password, key or token** in logs. That is a guard, not a guarantee.
- **It writes one file**, `~/Library/Application Support/InfoWindow/samples.csv`: processor, memory and log rate for 30 days. Nothing else on a Mac keeps those.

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

## Limits

- Built and used on one Mac, with a nightly build of cmux 2.0. The records it reads belong to other tools and can change without notice.
- Short commands can finish before the pane sees them live. They show up later, from the chat's record.
- Each time you open it you get another tab; cmux does not reuse one that is open.

## Licence

[GPL-3.0-or-later](LICENSE), because it links to cmux's pane SDK, which is under that licence. Product names belong to their owners.

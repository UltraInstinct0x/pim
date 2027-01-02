# Pim

**Use [Pi Roam](https://pi.dev/roam) from your iPhone.** An unofficial app.

It comes in two parts, both in this repository:

- **The iPhone app**, where you start, follow and steer your agents.
- **A small Pi Roam plugin**, which you add to the Pi on your Mac so the app can talk to it.

Your agents, chats and files stay on your Mac. The app does nothing without Pi Roam.

> [!IMPORTANT]
> **Pim is not made, endorsed or supported by Earendil.** [Pi Roam](https://pi.dev/roam) is made by
> [Earendil](https://earendil.com), and the Pi and Pi Roam names and logos are theirs. Please report problems with this
> app [here](https://github.com/gvkhosla/pim/issues), not to them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" width="100%" alt="Pim: use Pi Roam from your iPhone. Home with a question to answer and a session at work, and the spaces with their state">
</picture>

- **See what needs you** first: answer your agents' questions right on Home
- **Widgets** on the Home Screen: what needs you and what is working, at a glance
- **Run many at once:** what each session does now, its threads (subagents grouped, archived or restored, with their last reports) and the other agents writing there, and one message, stop or move for several
- **A chief**, if you want one: an agent that hands work to sessions across your spaces and checks what comes back
- **Ask Pi** by typing or talking, from Home, a space, Siri or the Action button
- **Follow the work live**: every command, file and edit, with its output or changed lines on a tap
- **Use other machines**: add a server over SSH, have Pi set up a new one, and pick where a session works
- **Open in Pi Roam**: the full page inside the app, for what has no screen here yet (iOS 26.2 or later)
- **Send screenshots**, photos and files
- **Pick the model** and how hard it thinks, per session
- **Goals** that you and your agents check off together
- **Bots' jobs**: what each bot took on, waiting or working or sleeping or ended, with a cancel; a run of bot notices folds into one line
- Rename, pin, move and archive sessions

## On the web, without Xcode (new, being tried out)

Pim is also an app inside Pi Roam. Add the plugin (step 1) and let your phone reach your Mac (step 2), then in Safari,
signed in to your Pi, open `https://<your address>/x/khosla.ios/phone` and follow its three steps. It opens from the home
screen like an app, updates by itself, and can alert you. Siri and the Action button need the iPhone app.

## See it

<p align="center">
  <img src="docs/demo.gif" width="300" alt="An agent's question is answered on Home, a session's three agents are opened, and the chief is asked how everything is">
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/more-dark.png">
  <img src="docs/more-light.png" width="100%" alt="The chief's overview, a session's three agents, a goal with steps to check off, and two sessions selected">
</picture>

## Set it up

**You need**

- A Mac running [Pi Roam](https://pi.dev/download) 1.11 or newer
- [Xcode](https://apps.apple.com/app/xcode/id497799835) 26 or newer, opened once
- An iPhone with iOS 26 or newer, and a cable
- [Tailscale](https://tailscale.com/download), free, on both the Mac and the iPhone, signed in to the same account

### 1. Add the plugin to Pi

In Pi Roam, open **Plugins**, press **Add plugin** and paste:

```
https://github.com/gvkhosla/pim
```

### 2. Let your phone reach your Mac

In Terminal:

```sh
git clone https://github.com/gvkhosla/pim
cd pim
./connect.sh
```

It prints a private address. In Pi Roam, open Global's **Settings**, **This Pi**, **Public address**, and add it there.
Only devices on your own Tailscale network can open it.

The first time, Tailscale may show a link to turn on HTTPS. Open it, agree, and run `./connect.sh` again.

### 3. Put the app on your iPhone

1. In Xcode, open **Settings**, **Accounts** and add your Apple account. A free one works.
2. On the iPhone, turn on **Settings**, **Privacy & Security**, **Developer Mode**. If it isn't there, connect the
   phone to the Mac with Xcode open first.
3. Connect the iPhone, unlock it, and run:

```sh
./app/install.sh
```

If the iPhone says the developer isn't trusted, open **Settings**, **General**, **VPN & Device Management**, tap your
account and trust it.

### 4. Sign in

1. On the Mac, in Pi Roam: **Your settings**, **Sign-ins and security**, **Sign in another device**. A code appears.
2. On the iPhone, open **Pim** and tap **Scan code**. Use the button in the app, not the Camera app: the code works
   once, and Camera would spend it on Safari.

That's it. Ask Pi something.

### Multiple hosts and updates on this fork

Install the iPhone app once with the **same bundle ID and signing team** to retain the existing sign-in.
Use **Hosts → +** to scan another Pi’s device link. Hosts shows live sessions grouped by Pi; tap a host for
its Home, Goals and All tabs. **Home → Account → Sign out** only removes that Pi. Siri and Shortcuts use
the first remaining sign-in, identified on Hosts. Chiefs stay local to their own Pi.

For server-driven Home and Apps, update **the Pim plugin on each host** from this fork (including its web
facet; target Pi Roam 1.12). Keep the plugin name `khosla.ios`; don’t install a duplicate. Older Pim servers
can still supply sessions without the layout endpoint.

- Home fetches the host’s [layout](layout.ts) on launch, return to foreground and pull-to-refresh.
  Update the plugin to reorder or retitle sections, set `limit` (1–50) on `newAnswers` or `nextUp`, or add
  `{ kind: "notice", title: "…" }` or `{ kind: "page", title: "…", path: "/at/w/…" }`.
  Keep one `needsYou` and one `spaces`. Offline or unsupported data keeps the last valid layout or the built-in one.
- **Apps** on Hosts or Home opens that Pi’s listed Roam apps as a grid of tiles, like Pi’s own Home: a tile
  opens the app’s page, pushed like any other screen of Pim (no sheet, no Done). Reopen it or tap Refresh after
  installing or removing plugins. Custom screens run in Roam (iOS 26.2+); for composer-only extensions open the
  session’s menu → **Open in Pi Roam**, which opens a page the same way. Plugins without a listed app don’t get a
  launcher row.
- New native components still require an iPhone build. The layout cannot download Swift code or define
  arbitrary native commands.

### Or let Pi do it

Paste this into a Pi Roam session on your Mac:

> Set up https://github.com/gvkhosla/pim on this Mac and my iPhone. Read its README and scripts first, tell me
> what you will change, and ask me for the steps only I can do.

## Good to know

- **Every 7 days** an app signed with a free Apple account stops opening. Run `./app/install.sh` again; you stay signed
  in. With a paid Apple Developer account it lasts a year.
- **Your Mac has to be awake.** Asleep, it can't be reached.
- **Alerts may come late.** Without a push server, iOS decides when the app may look for answers.
- **Widgets show what the app last read.** The app leaves the card its widgets draw (which host, when it was read,
  what waits on you, what works, and the three sessions the widget shows) in an App Group, and refreshes them when
  that card changes (and the "last read" time every 15 minutes at most). Nothing else of your Home (question texts,
  choices, tools, the chief, the list of places with their ids) reaches the widget; the short place name a drawn
  session line shows is part of the card. On a locked screen the card's data (host name, counts, session names and
  places, state marks, times) is hidden, leaving only the app mark and, with no card yet, "Open Pim". An App Group
  needs a paid Apple Developer account: with a free account `install.sh` builds without one and the widget only says to open Pim. After upgrading to
  a paid account, run `./app/install.sh` again: it retries the App Group each time.
- **Session widgets on the Home Screen.** A session HTML widget can opt in to the Home Screen by keeping a small manifest in its shared state at `state.pim.manifest` (set with the widget's state, e.g. `change_state` or its own `pi.state.change`):

  ```json
  {
    "schema": 1,
    "title": "Budget",
    "families": ["small", "medium"],
    "state": "summary",
    "view": {
      "items": [
        { "type": "stat", "label": "Spent", "value": { "$": "spent" }, "delta": { "$": "delta" } },
        { "type": "badge", "label": { "$": "status" }, "tone": { "$": "tone" } }
      ]
    }
  }
  ```

  `schema` must be 1, `title` is 1–80 characters, `families` is any of `small`, `medium`, `large` (default `small`, `medium`), `state` optionally names a path inside the widget's state (dot-separated keys and array indexes), and `view` is a Genui tree (at most 32 KiB, 12 levels deep). `mode` is optional: `"snapshot"` (the default) draws the widget's HTML rendered by the app at the Home Screen family's size, so the widget looks exactly like the HTML widget; `"native"` opts out and keeps the resolved Genui spec drawn by the widget extension. A value written `{"$":"path"}` is a binding, resolved by the plugin from the selected state: numbers in text become short text, booleans become `"true"/"false"`, and missing/null values drop the field. Figure fields that GenuiWidget reads strictly keep their JSON type instead — a `ring`/`bar`'s `value`, `total`, `percent`, `progress` and sizes are numbers (a numeric string is read as a number), an image's `width`/`height`/`cornerRadius` too, a `toggle`'s `value`/`on`/`checked` is a boolean — and a `spark`'s `values` may bind a whole series of 2–30 numbers as well as bind each point.

  The resolved spec is a GenuiWidget v2 spec (genui-swift 0.6.0): besides `items`, `view` may carry `background` (a colour, `{"type":"gradient",…}` or `{"type":"image",…}`), `containerBackground` (`true` paints the background behind the whole widget with WidgetKit's `.containerBackground(for: .widget)`) and per-family `views` (`small`/`medium`/`large`, each with its own `items`, `gap`, `background`). The same three keys are accepted at the manifest's top level too, merged under whatever `view` itself sets. A v2 example:

  ```json
  {
    "schema": 1,
    "title": "Seri",
    "families": ["small", "medium"],
    "state": "summary",
    "view": {
      "containerBackground": true,
      "background": {
        "type": "gradient", "angle": 90,
        "stops": [{ "color": { "$": "from" }, "location": 0 }, { "color": "#0f172a", "location": 1 }]
      },
      "items": [{ "type": "text", "content": { "$": "note" } }],
      "views": {
        "small": { "items": [{ "type": "ring", "value": { "$": "count" }, "total": { "$": "goal" }, "label": "Seri" }] },
        "medium": { "items": [
          { "type": "bar", "value": { "$": "count" }, "total": { "$": "goal" }, "label": "Used" },
          { "type": "spark", "values": { "$": "series" }, "label": "Week" }
        ] }
      }
    }
  }
  ```

  The plugin checks it, resolves it on the server (the phone never receives the widget's HTML or the rest of its state), and lists it in `GET /x/khosla.ios/widgets/sources`. In the app, the source catalog is refreshed from that route and left in the App Group; add a **Session widget** on the Home Screen, long-press it → **Edit Widget** → **Source** to pick one. Tapping it opens the widget's sheet in Pim (`pim://widget?host=…&session=…&id=…`).

By default a source is drawn from a **snapshot of its HTML**: while Pim is in the foreground and a source's version or state revision changed since its last render, the app loads the widget's signed one-time host page (the same page its in-app card uses — no sign-in injected, a non-persistent web view, only this Pi's pages; `send`/`state.change` refused, so a capture changes nothing) at the family's design size (170×170, 360×170 or 360×380 pt) in an offscreen WKWebView, waits for load, the frame's paint and its state plus a short settle, and captures a 3x PNG (510×510, 1080×510 or 1080×1140 px) into the App Group's `widget-snapshots/<host>-<id>-<family>.png`, recording the source's version and revision in `widget-snapshots/index.json` before reloading the widget timelines. Captures are sequential and capped (6 MiB a PNG, 64 files / 48 MiB in total, oldest dropped) and cancelled when the app leaves the foreground. The widget shows that PNG full-bleed (content margins disabled) only when its version and revision match the catalog source; until then (or for `mode: "native"` sources) it draws genui-swift's WidgetKit-safe `GenuiWidget` subset — `text`, `row`, `col`, `grid`, `card`, `stat` (with `delta` and `spark`), `badge`, `callout`, `keyvalue`, `list`, `divider`, `spacer`, `image`, `avatar`, `ring` (or `progress` with `"variant":"ring"`), `bar`, `spark`, and `button`/`toggle` (drawn disabled for now: button/toggle actions need an App Intent bridge, phase 2) — with widget limits (40 nodes, depth 4, 200-character strings, 8 list/key-value entries, 30 spark points, 64 KiB raw JSON). `table`, charts, other interactions and unknown types are dropped there (use the Pim card or HTML frame for those). Image and avatar sources resolve to files the app leaves in the App Group's `widget-images/<id>` folder (only the base name is used) or the bundle's assets; a missing image draws the package's widget-safe placeholder. A widget without a valid manifest, or whose resolved view has no nodes or is over 64 KiB, is not a source; the source picker simply omits it.
- **To update:** `git pull`, then `./app/install.sh`, and update the plugin on Pi's Plugins page.
- **Diagrams in answers** (a `mermaid` code block) are drawn in the app, the way Pi Roam's page draws them. One that
  can't be drawn shows its code instead.

## Other machines

Agents can work on a server instead of your Mac. Your Mac still runs Pi and directs them, so it has to stay awake.

- **Add a server you have:** tap your account on Home, **Machines**, **Server over SSH**. Compare the fingerprint it shows
  with your provider's before you trust it. Pi signs in with the SSH keys already on your Mac.
- **Have Pi create one** at Hetzner, exe.dev, Vakna or elsewhere: this starts a session that is told to show you the
  price and wait for your yes. You need an account there, signed in on your Mac.

Then pick it with the folder button when you ask, or under **Works on** in a session's menu.

## Is it safe?

- Nothing is put on the public internet. The address works only on your Tailscale network, over https.
- Everybody still has to sign in. The app uses Pi's own sign-in, kept in the iPhone's keychain, and can do what you can
  do in Pi, nothing more.
- Lost your phone? In Pi: **Your settings**, **Sign-ins and security**, **Sign-ins**, and sign it out. Remove it from
  Tailscale too.
- What you ask goes from your Mac to the model provider you chose, as always with Pi. Dictation stays on the phone where
  your language allows it; otherwise Apple handles the audio.
- The app collects nothing. A Pi plugin can reach everything in your Pi, so read this one before you install it.

To undo it all: `./connect.sh off`, remove the address and the plugin in Pi, and delete the app.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| Could not connect to the server | Turn Tailscale on on the phone; wake the Mac |
| "This link was used or has expired" | Make a new code; each works once, for 10 minutes |
| "This Pi doesn't have the iOS app plugin" | Step 1, and check that it is on |
| Pi answers with 403 in Safari | Add the address under Public address (step 2) |
| The build stops at signing | Open Xcode, Settings, Accounts, and sign in again |
| Wrong iPhone or account | Delete `app/Local.xcconfig` and run `./app/install.sh` again |
| The widget says to open Pim | Open Pim and let it read your Pi; with a free Apple account widgets can't share its data. On a paid account, run `./app/install.sh` again to retry the App Group |

## How it works

The root of the repository is the plugin, [`app/`](app) the SwiftUI app. The plugin serves JSON under
`/x/khosla.ios/`; every request is signed in and acts as that person through the objects Pi's own pages use, so Pi's
roles decide what it may see and do. Spaces are Pi's projects. A goal is a Pi document with checkboxes. Files travel over
Pi's own upload and download. A widget's send is drawn as the widget itself, in a web view of its own: the app loads
the one-time address of a host page that shows the widgets plugin's sandboxed frame in an iframe and relays its bridge
(`pi.send`, `pi.state`, `pi.presence`) to the app, never a widget's HTML in a page of Pi's. The app makes the bridge's
requests (`send`, `state`) itself as the person, with its own sign-in; the page holds no bearer token.

Bots' jobs are read and cancelled through howaboua.bots' own `JobsPage` object held as the signed-in person: its admission and visibility decide what is listed and what may be cancelled. The plugin ships a copy of that remote declaration (name, version and shape — Chord binds by all three); without the bots plugin the sheet says the bots are not available.

The chief is an ordinary session with instructions of its own (change them in its Settings) and the Editor role in the
spaces you pick, so it can start, write to, move and archive sessions there. It is told to ask before it sends, buys,
publishes or deletes anything; that is an instruction, not a lock. Archive the session to be rid of it. Several agents at
once use more of your model budget.

<details>
<summary>Routes</summary>

| Route | Does |
| --- | --- |
| `GET ui` | versioned native Home sections for this Pi |
| `GET home` | spaces and sessions, what the working ones do, open questions, the chief |
| `POST questions/:id/answer` `{ text }`, `decline` | answers a question |
| `POST chief` `{ spaces }` | makes the chief, or lets it into more spaces |
| `GET sessions/:id/agents` | its subagents not archived (`agents`) and archived (`archived`), and whether the person may archive them (`canArchive`); `?agent=` on a session reads one |
| `GET sessions/:id/threads` | its main conversation's model (`main`, `mainModel`) and its subagent threads (not archived and archived) with fork, model and failed reason in words, plus `canArchive` |
| `POST sessions/:id/agents/:conversation/archive` `{ archived }` | archives a subagent, or restores it (`archived: false`) |
| `POST sessions/:id/agents/archive-all` | archives every finished subagent (done or failed) |
| `POST sessions` `{ place?, text?, name?, model?, requestId }` | starts a session |
| `GET sessions/:id?items=&live=` | the transcript; with the versions seen, waits for a change |
| `POST sessions/:id/messages` `{ text, files?, agent?, after?, requestId }` | sends, into the run or after it; a repeated `requestId` is taken once |
| `POST sessions/:id/files` `{ name }` | where to upload a file for the next message |
| `POST sessions/:id/stop`, `read`, `name`, `pin`, `move`, `archive`, `restore`, `model` | changes a session |
| `GET sessions/:id/models`, `GET models?place=` | the models offered |
| `GET sessions/:id/steps/:entry?call=` | one step whole: input, output, changed lines |
| `GET sessions/:id/location`, `POST …` `{ machine, folder }` | where a session works, and moving it |
| `GET machines`, `POST machines/scan`, `POST machines` | the machines, a server's keys to compare, and adding it |
| `GET archived` | archived sessions |
| `POST spaces` `{ name }`, `POST spaces/:id/name` | makes and renames spaces |
| `GET sessions/:id/things` | the session's own things: its documents with previews and progress, its questions waiting or settled, and its widgets |
| `GET bots/jobs` | what the howaboua.bots bots took on, through the bots plugin's own jobs object: each job's bot (name and session), title, state, note, what it says and updatedAt; `available: false` when the bots plugin isn't there |
| `POST bots/jobs/:job/cancel` | cancels a job through the bots plugin's own cancel (which checks the person may write to its bot) |
| `GET documents`, `GET documents/:workspace/:id`, `POST …/step`, `POST …/name` | documents, goals, checking a step off, and renaming a document |
| `GET widgets/sources?session=&ids=` | the iOS Home Screen session widget catalog: up to 30 resolved sources (state manifest checked, bindings resolved; HTML never sent). `?session=` limits to one session, `?ids=` (at most 30) to named widgets |
| `GET sessions/:id/widgets` | the session's HTML widgets: their names, newest versions, errors an open frame reported, and `eligible` with manifest `title`/`families` when it is a source |
| `GET sessions/:id/widgets/:widget/source` | one widget's resolved source, or `{ source: null }` when it is not iOS-eligible |
| `GET sessions/:id/widgets/:widget/frame?version=` | one version's one-time address in the widgets plugin's sandboxed frame, with the widget's newest version and its errors |
| `GET sessions/:id/widgets/:widget/view-url?version=` | one-time signed address of the widget's host page (the wrapper the app opens, which frames the widget and carries its bridge) |
| `POST sessions/:id/widgets/:widget/send` `{ version, json, requestId }` | a frame's `pi.send`: the value delivered to the session's agent |
| `GET sessions/:id/widgets/:widget/state`, `POST …/state` `{ ops }` | the widget's state and revision, and a frame's `pi.state.change` applied (answers `{ revision }`) |
| `GET widget-host/:session/:widget/:version` | the signed host page (one use, HTML) the app's web view opens; the frame's bridge talks to the app |

</details>

### Develop

The server tests start a real, temporary Pi. They need Pi Roam's packages in a `node_modules` folder above the
repository, and Node 26.15.1: `npm test`. `test/demo.ts <file>` keeps such a Pi running with sample sessions and writes a
sign-in link to the file; the app's tests use it:

```sh
cd app && xcodegen generate
TEST_RUNNER_ROAM_LINK="$(cat link.txt)" xcodebuild test -project Roam.xcodeproj -scheme Roam \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The shared widget and link code has unit tests that need no simulator: `./app/Tests/run.sh` (macOS, Xcode's
`swiftc`), covering `PimLink.widget`, the `SessionWidgetStore` App Group catalog (round-trip, unchanged drawing no
reload, host forget, 128 KiB trim), `WidgetSourcePayload`, the widget image-id rules (`WidgetImageRules`), and
genui-swift's `GenuiWidget` v2 spec reader (compiled from a genui-swift 0.6.0 checkout — `GENUI_SWIFT` names one when
it is not under `~/Developer` or Xcode's SourcePackages). The plugin's source tests live in `test/sources.test.ts` (`npm test`). `pictures/make.sh` makes the pictures, the film and the icon anew, from the app and a Pi with invented
projects.

`app/Shared` is the code the app and its widgets both compile: the models Pi answers with, the look, and
`WidgetStore`, which leaves each host's card for `app/Widgets` to draw in the App Group's container
(`ROAM_APP_GROUP`). The card is only the fields the widget reads, cut from Home when the app writes it: the footer
counts and at most three session lines, never question texts, choices, tools, the chief or the list of places with
their ids (only the short place name a drawn session line shows). Each card is a small JSON file written atomically, and the app reloads the widget timelines only after the write has landed, so a
widget waking to a reload never reads an older or half-written card. The app writes there when it reads a Home whose
card differs (on screen in `SessionsModel.refresh`, in the background in `Notifier.look`) and reloads then. Changes
the card does not hold cost no write and no reload; the header's "last read" time refreshes at most every 15 minutes
while the card stays the same. Widgets make no requests of their own: Pi's token stays in the app. The `PimWidgets`
scheme in Xcode runs the widget preview; `pim://` (`PimLink`, whose host and id are checked) is how a widget opens a
session, and `pim://widget?host=…&session=…&id=…` opens a session widget's sheet. The session widget catalog is a
second small App Group file (`session-widgets.json`, at most 128 KiB), written by the app from `GET widgets/sources`
(refreshed when following every 30 seconds, on foreground, when a session opens, and in the background for at most 12
already-known source ids) and read by `app/Widgets/SessionWidget.swift`'s `AppIntentConfiguration` through
`WidgetSourceQuery`. The extension makes no network requests: it shows the PNG the app rendered for the source's
version/revision and family from the App Group's `widget-snapshots/` folder (written by `WidgetSnapshotRenderer` in
the foreground, bounded and cancelled when Pim leaves the screen), or falls back to genui-swift's `GenuiWidgetView`
(its WidgetKit-safe `GenuiWidget` product, pinned at 0.6.0 in `app/project.yml`), with the widget theme in
`app/Shared/Look.swift` and images from `app/Shared/WidgetImageLoader.swift`.

Not there yet: push notifications, a share sheet, Live Activities, and scrolling back past the newest messages. Issues
and pull requests are welcome.

## Credits

**What is theirs:** [Pi Roam](https://pi.dev/roam), and the Pi and Pi Roam names and logos, belong to
[Earendil](https://earendil.com). Pim connects to Pi Roam and is built on its plugin API; its own logo is a
nod to theirs. Credit to
[@badlogicgames](https://x.com/badlogicgames), [@mitsuhiko](https://x.com/mitsuhiko) and the team, who built what makes
this possible.

**What is ours:** the app and plugin code in this repository, vibe-slopped by
[@geetkhosla](https://x.com/geetkhosla) and inspired by
[@amadad](https://x.com/amadad/status/2136579239147082049)'s iOS app.

The app's typeface is [Atkinson Hyperlegible Next](https://github.com/googlefonts/atkinson-hyperlegible-next), under the
[SIL Open Font License](app/Sources/Fonts/OFL.txt).

Diagrams in answers are drawn with [Pele](https://github.com/obsidianmd/pele), under the
[MIT licence](app/Sources/Diagrams/pele.LICENSE.txt): the same renderer Pi Roam's page uses.

The [MIT licence](LICENSE) here covers that code only. It gives no rights to Earendil's names or logo; see
[their brand guidelines](https://elanor.earendil.com/brand).

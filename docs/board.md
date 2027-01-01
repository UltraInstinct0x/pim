# The board app (`khosla.ios.board`)

A Kanban-style board that lives in Pi Roam as a **plugin app** (not a server route, not a screen of the iPhone
app). It is the first slice of it: the design decisions below and the whole read-only board.

## What it is

Open it from Switch app (`?app=khosla.ios.board`), the app tiles, or a place's Opens with. At a place it lays out
the places right below it (Pi's own children at home) as columns; a card is a link that opens that place.

```
Failed      Working      New answers      Idle
┌──────┐    ┌──────┐     ┌──────────┐     ┌──────┐
│ run  │    │ run  │     │ answer   │     │ …    │
│ failed│   │ going│     │ not opened│    │      │
└──────┘    └──────┘     └──────────┘     └──────┘
```

`Needs you` is drawn in front while it has cards (see *Columns*).

## Data source: the workspace row's own facts, not beads

The issue asked which data the board reads: beads or sessions. **Sessions and places, through the things layer**,
for these reasons:

- Every workspace row already carries, live and without a store of our own, what a board needs:
  `ChildRow.presence` (`attention`: `failed` · `working` · `needs-you` · `none`, `summary` with its
  `answeredAt` and `reason`, `marks` with the reader's `pi.sessions.read-at`, and `touchedAt`).
- `useWorkspace(place, ["children"])` is the same hold the coding rail reads, followed only while watched
  (`children` is a followed member), so the board re-renders when a run starts, fails or answers. No polling, no
  route of our own, no server code.
- Beads data (`bd`) is a project-local Dolt database: a page cannot read it, and exposing it would be a server
  route of this plugin plus a new source of truth that Pi Roam itself doesn't know. It fits a later slice as its
  own column source (see *Later slices*), not as the first one.

## Columns: one rule, the one every sidebar row already follows

For a session, the column is exactly `markOf` (`plugins/sessions/status.ts`), so the board can never disagree with
the status mark beside a session's name in the coding rail:

| Column       | Rule                                                        |
| ------------ | ----------------------------------------------------------- |
| `needs-you`  | `attention === "needs-you"`                                  |
| `failed`     | `attention === "failed"`                                     |
| `working`    | `attention === "working"`                                    |
| `unread`     | no attention, and the reader's `pi.sessions.read-at` mark is before the summary's `answeredAt` |
| `idle`       | anything else present                                        |

- **Order**: what asks most of a person first (a question waiting, a crash, a run under way, an answer not looked
  at, the rest).
- **Within a column**, newest `touchedAt` first; ties keep the list's order. `touchedAt` is the newest message or
  answer (never a run's steps), so cards don't jump while an agent works.
- **Always drawn**: `failed`, `working`, `unread`, `idle` — an empty column says "nothing here", which is worth
  reading. **`needs-you` only while it has a card**: no plugin produces that attention for a session today (the
  sessions plugin's `factsOf` says so), so an always-empty column would only puzzle. It appears the moment a
  plugin raises it.
- **Inert rows** (on a path to where the reader is present, not present there) have no facts and no address to
  open: they are left out.
- A **failed** card shows its words, never its code: the reason in the summary goes through the sessions plugin's
  `useFailureWords` ("Rate limited", "Out of turns", …), the same words the rail shows.

## The app in Pi Roam's frame

- `appView(self, { id: BoardApp, title, icon, component: BoardAppView, route: boardRoute, settingsPiece: "settings" })`:
  a listed app, so Switch app, the corner button's menu, the app tiles and Opens with offer it.
- At home (`/`) the board has no path: it lays out Pi's children.
- On a target it can't show (a thing, a person, a group) it draws `AppCannotShow`, Pi Roam's own words and ways on.
- `~settings` hosts the focused place's `Settings` face inside the app (`settingsPiece`), so a Settings move made
  from the board stays in the board.
- Layout only in `board.module.css` (a container query turns the columns into a 4-up grid from 40rem), the page's
  own semantic tokens for type and colour, so the board reads the same in light and dark and on a phone.
- Nothing is written: the board is a view of facts, not a second place to move work around.

## Later slices

1. **Beads as a source**: a column per beads status (`open`/`in_progress`/`blocked`/`closed`), read through a
   route of this plugin (`bd`'s JSON export) — its own hold, its own error line, and the columns named by
   whichever source the place chooses.
2. **`Done`**: archived sessions live in the archive list, a separate hold; a `Done` column can come from it.
3. **A Home tile** (`homePart`, `slot: "tile"`) and a pixel glyph for the board.
4. **Drag between columns** would need a column that is a place's *state*, which facts alone don't give: a
   session's column is derived (its run), never written.

## Files

| File                | What it holds                                                        |
| ------------------- | -------------------------------------------------------------------- |
| `board-columns.ts`  | the pure rules: `columnOf`, `boardCards`, `byColumn`, `shownColumns`, `reasonOf` |
| `board-app.tsx`     | `BoardAppView`: the columns, the cards, the frame's cases            |
| `board-route.ts`    | the app's piece: `` (board) or `~settings`                            |
| `board-contract.ts` | the app's id (`khosla.ios.board`)                                     |
| `board-messages.ts` | the board's texts (English)                                           |
| `board.module.css`  | layout and the page's tokens                                          |
| `test/board.test.ts`| the rules, without a page                                             |

// The board's rules, without a page: which column a row's facts put it in, how the columns are ordered, and what the
// app's piece of the address reads. The facts are the ones `ChildRow.presence` gives (`pi.things`' `Workspace` hold),
// so a test builds them by hand: nothing here talks to a server.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, it } from "node:test";
import {
	createLanguage,
	PI_WORKSPACE,
	renderMessage,
	type MessagesReport,
	type MessagesSource,
	type Translation,
	type TranslationIndex,
	type WorkspaceId,
} from "@earendil-works/pi-roam/v1";
import type { Target } from "@earendil-works/pi-roam/v1/web";
import type { ViewPick } from "@earendil-works/pi-roam/v1/web/kit";
import {
	boardCards,
	byColumn,
	type CardRow,
	columnOf,
	type PresentRow,
	READ_AT,
	reasonOf,
	shownColumns,
} from "../board-columns.ts";
import { boardRoute } from "../board-route.ts";
import { boardScreen, cardLink } from "../board-view.ts";
import { messages } from "../messages.ts";

/** A present row's facts with `fields` over the defaults (nothing waiting, touched at 0, no marks). */
function present(fields: Partial<PresentRow> = {}): PresentRow {
	return {
		kind: "present",
		touchedAt: 0,
		attention: "none",
		summary: null,
		marks: {},
		...fields,
	};
}

/** A card's row: `workspace` and `kind` from its id and kind (`session`, `project`), or the rest given. */
function row(workspace: string, presence: CardRow["presence"], kind = "pi.sessions.session"): CardRow {
	return { workspace, kind, name: `Name of ${workspace}`, leaf: kind === "pi.sessions.session", presence };
}

describe("columnOf", () => {
	it("takes the World's attention first: needs-you, failed, working", () => {
		assert.equal(columnOf(present({ attention: "needs-you" })), "needs-you");
		assert.equal(columnOf(present({ attention: "failed" })), "failed");
		assert.equal(columnOf(present({ attention: "working" })), "working");
	});

	it("reads an unopened answer off the reader's read mark against the summary's answeredAt", () => {
		const summary = { run: "idle", answeredAt: 2000 };
		assert.equal(columnOf(present({ summary, marks: { [READ_AT]: 1000 } })), "unread");
		// Opened up to the answer: idle.
		assert.equal(columnOf(present({ summary, marks: { [READ_AT]: 2000 } })), "idle");
		// Ahead (a device's clock): still opened.
		assert.equal(columnOf(present({ summary, marks: { [READ_AT]: 3000 } })), "idle");
	});

	it("is idle without a read mark, without an answer time, or with a summary of another shape", () => {
		assert.equal(columnOf(present({ summary: { run: "idle", answeredAt: 2000 } })), "idle");
		assert.equal(columnOf(present({ marks: { [READ_AT]: 1000 } })), "idle");
		assert.equal(columnOf(present({ summary: { busy: 0 }, marks: { [READ_AT]: 1000 } })), "idle");
		// The maps are open ones: a mark of another type says nothing (never "NaN < number").
		assert.equal(columnOf(present({ summary: { answeredAt: 2000 }, marks: { [READ_AT]: "1000" } })), "idle");
	});

	it("does not let an opened answer or an idle summary hide a run going on", () => {
		const summary = { run: "busy", answeredAt: 1000 };
		assert.equal(columnOf(present({ attention: "working", summary, marks: { [READ_AT]: 0 } })), "working");
	});
});

describe("boardCards", () => {
	it("leaves out an inert row", () => {
		const cards = boardCards([row("a", { kind: "inert" }), row("b", present({ attention: "working" }))]);
		assert.deepEqual(
			cards.map((card) => card.row.workspace),
			["b"],
		);
	});

	it("puts cards in the columns' order: what waits on the reader, failed, working, unread, idle", () => {
		const cards = boardCards([
			row("idle", present({ touchedAt: 5 })),
			row("unread", present({ summary: { answeredAt: 10 }, marks: { [READ_AT]: 1 }, touchedAt: 4 })),
			row("working", present({ attention: "working", touchedAt: 3 })),
			row("failed", present({ attention: "failed", touchedAt: 2 })),
			row("needs", present({ attention: "needs-you", touchedAt: 1 })),
		]);
		assert.deepEqual(
			cards.map((card) => [card.column, card.row.workspace]),
			[
				["needs-you", "needs"],
				["failed", "failed"],
				["working", "working"],
				["unread", "unread"],
				["idle", "idle"],
			],
		);
	});

	it("keeps each column newest touch first and ties in the list's own order", () => {
		const cards = boardCards([
			row("old", present({ attention: "working", touchedAt: 100 })),
			row("new", present({ attention: "working", touchedAt: 300 })),
			row("tie-a", present({ attention: "working", touchedAt: 200 })),
			row("tie-b", present({ attention: "working", touchedAt: 200 })),
		]);
		assert.deepEqual(
			cards.map((card) => card.row.workspace),
			["new", "tie-a", "tie-b", "old"],
		);
	});
});

describe("byColumn and shownColumns", () => {
	const rows = [
		row("a", present({ attention: "failed" })),
		row("b", present({ attention: "working" })),
		row("c", present({})),
	];
	const cards = boardCards(rows);

	it("splits the cards by column", () => {
		const by = byColumn(cards);
		assert.deepEqual(
			by.failed.map((card) => card.row.workspace),
			["a"],
		);
		assert.deepEqual(
			by.working.map((card) => card.row.workspace),
			["b"],
		);
		assert.equal(by.idle.length, 1);
		assert.equal(by.unread.length, 0);
		assert.equal(by["needs-you"].length, 0);
	});

	it("draws the four session columns always, and needs-you only while it has a card", () => {
		assert.deepEqual(shownColumns(byColumn(cards)), ["failed", "working", "unread", "idle"]);
		const withNeeds = boardCards([...rows, row("q", present({ attention: "needs-you" }))]);
		assert.deepEqual(shownColumns(byColumn(withNeeds)), ["needs-you", "failed", "working", "unread", "idle"]);
	});
});

describe("reasonOf", () => {
	it("answers a failed run's reason as its summary gives it, and nothing for other rows", () => {
		assert.equal(reasonOf(row("a", present({ attention: "failed", summary: { run: "failed", reason: "model_error" } }))), "model_error");
		assert.equal(reasonOf(row("a", present({ attention: "failed", summary: { run: "failed" } }))), undefined);
		assert.equal(reasonOf(row("a", present({ summary: { reason: 3 } }))), undefined);
		assert.equal(reasonOf(row("a", { kind: "inert" })), undefined);
	});
});

describe("boardRoute", () => {
	it("reads no segments as the board and ~settings as the Settings face", () => {
		assert.deepEqual(boardRoute.parse([]), { value: "board", inner: [] });
		assert.deepEqual(boardRoute.parse(["~settings"]), { value: "settings", inner: [] });
	});

	it("refuses anything else: a malformed piece is a trust boundary", () => {
		assert.equal(boardRoute.parse(["deploy-fix"]), undefined);
		assert.equal(boardRoute.parse(["~settings", "more"]), undefined);
		assert.equal(boardRoute.parse(["~other"]), undefined);
	});

	it("formats each value back into segments the parse reads", () => {
		for (const value of ["board", "settings"] as const) {
			assert.deepEqual(boardRoute.parse(boardRoute.format(value)), { value, inner: [] });
		}
	});
});

const ws = (id: string) => id as WorkspaceId;
const pathOf = (...ids: string[]) => ids.map((workspace) => ({ workspace: ws(workspace) }));

/** A target of `kind`: a workspace, a thing, a person or a group at workspace `w`. */
function target(kind: "workspace" | "thing" | "person" | "group", workspace: string, id = "x"): Target {
	const base = { workspace: ws(workspace) };
	switch (kind) {
		case "workspace":
			return { kind, ...base };
		case "thing":
			return { kind, ...base, thing: id as never };
		case "person":
			return { kind, ...base, person: id as never };
		case "group":
			return { kind, ...base, group: id as never };
	}
}

describe("boardScreen", () => {
	it("lays out Pi's children at home and the place's own rows at the app's start", () => {
		assert.deepEqual(boardScreen({ root: null, path: [], focus: null, piece: "board" }), {
			kind: "board",
			place: PI_WORKSPACE,
		});
		assert.deepEqual(boardScreen({ root: ws("w"), path: pathOf("pi", "w"), focus: null, piece: "board" }), {
			kind: "board",
			place: ws("w"),
		});
	});

	it("shows the children of a workspace focus instead of AppCannotShow (rooted, deeper, or named by ?app=)", () => {
		// Deeper than the app's root: Pi Roam hands the child as a workspace focus.
		assert.deepEqual(
			boardScreen({ root: ws("w"), path: pathOf("pi", "w", "c"), focus: target("workspace", "c"), piece: "board" }),
			{ kind: "board", place: ws("c") },
		);
		// Named by ?app=/Switch app with no Opens with on the path: root is null and focus the workspace itself.
		assert.deepEqual(
			boardScreen({ root: null, path: pathOf("pi", "w"), focus: target("workspace", "w"), piece: "board" }),
			{ kind: "board", place: ws("w") },
		);
	});

	it("cannot show a thing, a person or a group", () => {
		for (const kind of ["thing", "person", "group"] as const) {
			const focus = target(kind, "w");
			assert.deepEqual(
				boardScreen({ root: null, path: pathOf("pi", "w"), focus, piece: "board" }),
				{ kind: "cannot-show", target: focus },
			);
		}
	});

	it("hosts a focused place's or thing's Settings face, and the place's own at the app's start", () => {
		const place = target("workspace", "w");
		assert.deepEqual(
			boardScreen({ root: ws("w"), path: pathOf("pi", "w"), focus: place, piece: "settings" }),
			{ kind: "settings", target: place },
		);
		// At the app's start focus is null: the path's last row is the focused place.
		assert.deepEqual(
			boardScreen({ root: ws("w"), path: pathOf("pi", "w"), focus: null, piece: "settings" }),
			{ kind: "settings", target: place },
		);
		const thing = target("thing", "w");
		assert.deepEqual(
			boardScreen({ root: null, path: pathOf("pi", "w"), focus: thing, piece: "settings" }),
			{ kind: "settings", target: thing },
		);
		// A person has no Settings face in the app.
		const person = target("person", "w");
		assert.deepEqual(
			boardScreen({ root: null, path: pathOf("pi", "w"), focus: person, piece: "settings" }),
			{ kind: "cannot-show", target: person },
		);
		// At home there is no place to host Settings for: the board.
		assert.deepEqual(boardScreen({ root: null, path: [], focus: null, piece: "settings" }), {
			kind: "board",
			place: PI_WORKSPACE,
		});
	});
});

describe("cardLink", () => {
	const place = { workspace: "p", leaf: false };
	const leaf = { workspace: "s", leaf: true };
	const pick = (value: ViewPick): ViewPick => value;

	it("keeps a place that holds places in the board (a workspace link, no destination)", () => {
		assert.deepEqual(cardLink(place, undefined), { target: { kind: "workspace", workspace: ws("p") } });
	});

	it("opens a leaf in its own view by the view order's pick", () => {
		const view = pick({ kind: "view", shown: { kind: "workspace", entry: { id: "v" } as never } });
		assert.deepEqual(cardLink(leaf, view), {
			target: { kind: "workspace", workspace: ws("s") },
			to: { kind: "view", view: "v" },
		});
		const settings = pick({ kind: "settings" });
		assert.deepEqual(cardLink(leaf, settings), {
			target: { kind: "workspace", workspace: ws("s") },
			to: { kind: "settings" },
		});
		// Loading or no view: the workspace link (the board's empty state) is the fallback.
		for (const fallback of [pick({ kind: "loading" }), pick({ kind: "none" }), undefined]) {
			assert.deepEqual(cardLink(leaf, fallback), { target: { kind: "workspace", workspace: ws("s") } });
		}
	});
});

/** The host's composition (`composeTranslations`): one catalog per namespace and locale, conflicts reported. */
function compose(contributions: readonly Translation[]): { readonly index: TranslationIndex; readonly reports: string[] } {
	const catalogs = new Map<string, Map<string, { value: Translation; plugin: string }>>();
	const own = new Map<string, { value: MessagesSource; plugin: string }>();
	const reports: string[] = [];
	for (const translation of contributions) {
		if (translation.declaration !== undefined) {
			if (own.has(translation.namespace)) reports.push(`${translation.namespace}'s declaration is contributed twice`);
			else own.set(translation.namespace, { value: translation.declaration, plugin: "khosla.ios" });
		}
		let byLocale = catalogs.get(translation.namespace);
		if (byLocale === undefined) {
			byLocale = new Map();
			catalogs.set(translation.namespace, byLocale);
		}
		if (byLocale.has(translation.locale)) {
			reports.push(`${translation.namespace} in ${translation.locale} is contributed twice`);
			continue;
		}
		byLocale.set(translation.locale, { value: translation, plugin: "khosla.ios" });
	}
	const locales = [...new Set(contributions.map((translation) => translation.locale))].sort();
	return { index: { catalogs, own, locales }, reports };
}

describe("messages", () => {
	it("is one catalog in one namespace, composing without conflicts", () => {
		assert.equal(messages.namespace, "khosla.ios");
		const { index, reports } = compose(messages.translations);
		assert.deepEqual(reports, []);
		assert.deepEqual([...index.catalogs.keys()], ["khosla.ios"]);
		assert.deepEqual([...index.own.keys()], ["khosla.ios"]);
	});

	it("renders the app titles as Board and Pim, not raw keys", () => {
		const { index } = compose(messages.translations);
		const reports: MessagesReport[] = [];
		const language = createLanguage("en", index, (report) => reports.push(report));
		assert.equal(renderMessage(messages.message("board"), language), "Board");
		assert.equal(renderMessage(messages.message("title"), language), "Pim");
		assert.deepEqual(reports, []);
	});

	it("says a column's count as words", () => {
		const { index } = compose(messages.translations);
		const language = createLanguage("en", index, () => {});
		assert.equal(renderMessage(messages.message("count", 1), language), "1 place");
		assert.equal(renderMessage(messages.message("count", 3), language), "3 places");
	});
});

describe("board.module.css", () => {
	const css = readFileSync(new URL("../board.module.css", import.meta.url), "utf8");

	it("anchors the container query on the board's own wrapper", () => {
		assert.match(css, /\.board\s*\{[^}]*container-type:\s*inline-size/);
		assert.match(css, /\.board\s*\{[^}]*container-name:\s*board/);
		assert.match(css, /@container board \(inline-size >= 40rem\)/);
	});

	it("lays the columns out 4-up, and 5-up when needs-you makes a fifth", () => {
		assert.match(css, /@container board \(inline-size >= 40rem\)[\s\S]*repeat\(4, minmax\(0, 1fr\)\)/);
		assert.match(
			css,
			/@container board \(inline-size >= 40rem\)[\s\S]*\[data-ios-board-count="5"\][^{]*\{[^}]*repeat\(5, minmax\(0, 1fr\)\)/,
		);
	});
});

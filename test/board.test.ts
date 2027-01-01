// The board's rules, without a page: which column a row's facts put it in, how the columns are ordered, and what the
// app's piece of the address reads. The facts are the ones `ChildRow.presence` gives (`pi.things`' `Workspace` hold),
// so a test builds them by hand: nothing here talks to a server.

import assert from "node:assert/strict";
import { describe, it } from "node:test";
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

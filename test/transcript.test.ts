// The session screen's items: what people and agents said, with a plugin's posts marked so the app keeps them out of
// the chat, and a widget's send drawn as the widget and the value it sent.

import assert from "node:assert/strict";
import { it } from "node:test";
import type { EntryRecord } from "@earendil-works/pi-roam/v1/web";
import { itemsOf } from "../transcript.ts";

/** A committed input entry as the harness stores it: the sender block first, then what was said. */
function said(id: string, author: unknown, text: string): EntryRecord {
	return {
		id,
		conversationId: "1",
		kind: "pi.harness.input",
		data: { author },
		model: [{ role: "user", content: [{ type: "text", text: "who:" }, { type: "text", text }], timestamp: 1 }],
	} as unknown as EntryRecord;
}

it("marks a plugin's input, and only a plugin's", () => {
	const items = itemsOf(
		[
			said("1", { kind: "person", person: "p1", name: "Goku" }, "Plan the garden"),
			said("2", { kind: "plugin", plugin: "howaboua.bots", name: "Bots" }, "A bot posted"),
			said("3", { kind: "agent", session: "s1", name: "Chief" }, "From another session"),
			said("4", { kind: "person", person: "p2", name: "Ann" }, "Another person's message"),
		],
		"p1",
	);
	assert.deepEqual(items, [
		{ kind: "input", id: "1", author: "Goku", mine: true, text: "Plan the garden", files: [] },
		{ kind: "input", id: "2", author: "Bots", mine: false, plugin: true, text: "A bot posted", files: [] },
		{ kind: "input", id: "3", author: "Chief", mine: false, text: "From another session", files: [] },
		{ kind: "input", id: "4", author: "Ann", mine: false, text: "Another person's message", files: [] },
	]);
});

/** A widget's send as the harness stores a drawn input: the person's sender block first, then the value the agent reads. */
function sent(id: string, author: unknown, drawn: unknown): EntryRecord {
	return {
		id,
		conversationId: "1",
		kind: "pi.html-widgets.send",
		data: { harness: "drawn", author, drawn },
		model: [{ role: "user", content: [{ type: "text", text: "who:" }, { type: "text", text: "<widget-send>{}</widget-send>" }], timestamp: 1 }],
	} as unknown as EntryRecord;
}

it("draws a widget's send as the widget, not as the words the agent was sent", () => {
	const goku = { kind: "person", person: "p1", name: "Goku" };
	const items = itemsOf(
		[
			sent("1", goku, { widget: "w1", name: "Counter", version: 2, json: '{"clicks":3}' }),
			// A record that lacks what the card needs stays what the person's words were.
			sent("2", goku, { widget: "w1", name: "Counter" }),
			sent("3", { kind: "person", person: "p2", name: "Ann" }, { widget: "w1", name: "Counter", version: 1, json: "{}" }),
		],
		"p1",
	);
	assert.deepEqual(items, [
		{ kind: "widget", id: "1", author: "Goku", mine: true, widget: "w1", name: "Counter", version: 2, json: '{"clicks":3}' },
		{ kind: "input", id: "2", author: "Goku", mine: true, text: "<widget-send>{}</widget-send>", files: [] },
		{ kind: "widget", id: "3", author: "Ann", mine: false, widget: "w1", name: "Counter", version: 1, json: "{}" },
	]);
});

it("keeps a malformed widget's send as words, never a throw", () => {
	const goku = { kind: "person", person: "p1", name: "Goku" };
	const ok = { widget: "w1", name: "Counter", version: 2, json: "{}" };
	const raw = (id: string, data: unknown): EntryRecord =>
		({ ...sent(id, goku, ok), id, data }) as unknown as EntryRecord;
	const records: EntryRecord[] = [
		raw("1", null),
		sent("2", null, ok),
		sent("3", goku, null),
		sent("4", goku, { ...ok, version: 1.5 }),
		sent("5", goku, { ...ok, version: 0 }),
		sent("6", goku, { ...ok, version: "2" }),
		sent("7", goku, { ...ok, version: 1e300 }),
		sent("8", goku, { widget: "w1", name: "Counter", version: 1 }),
		sent("9", goku, { ...ok, name: "x".repeat(300) }),
		sent("10", goku, { ...ok, json: "x".repeat(70 * 1024) }),
		sent("11", { kind: "person", person: "p1", name: 7 }, ok),
		// The one well-formed record among them still draws as the widget.
		sent("12", goku, ok),
	];
	let items: ReturnType<typeof itemsOf> = [];
	assert.doesNotThrow(() => {
		items = itemsOf(records, "p1");
	});
	// The data-less record has no sender either, so it is no item; the other broken ones stay their words.
	assert.equal(items.filter((item) => item.kind === "input").length, 10);
	assert.equal(items.filter((item) => item.kind === "widget").length, 1);
	for (const item of items) {
		if (item.kind === "input") assert.equal(item.text, "<widget-send>{}</widget-send>");
		else assert.deepEqual(item, { kind: "widget", id: "12", author: "Goku", mine: true, ...ok });
	}
	// The items the app decodes carry only whole versions and bounded text.
	assert.ok(items.every((item) => item.kind !== "widget" || (Number.isSafeInteger(item.version) && item.version >= 1)));
});

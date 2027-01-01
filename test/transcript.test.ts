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
	const items = itemsOf([
		said("1", { kind: "person", person: "p1", name: "Goku" }, "Plan the garden"),
		said("2", { kind: "plugin", plugin: "howaboua.bots", name: "Bots" }, "A bot posted"),
		said("3", { kind: "agent", session: "s1", name: "Chief" }, "From another session"),
	]);
	assert.deepEqual(items, [
		{ kind: "input", id: "1", author: "Goku", mine: true, text: "Plan the garden", files: [] },
		{ kind: "input", id: "2", author: "Bots", mine: false, plugin: true, text: "A bot posted", files: [] },
		{ kind: "input", id: "3", author: "Chief", mine: false, text: "From another session", files: [] },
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
	const items = itemsOf([
		sent("1", goku, { widget: "w1", name: "Counter", version: 2, json: '{"clicks":3}' }),
		// A record that lacks what the card needs stays what the person's words were.
		sent("2", goku, { widget: "w1", name: "Counter" }),
	]);
	assert.deepEqual(items, [
		{ kind: "widget", id: "1", author: "Goku", mine: true, widget: "w1", name: "Counter", version: 2, json: '{"clicks":3}' },
		{ kind: "input", id: "2", author: "Goku", mine: true, text: "<widget-send>{}</widget-send>", files: [] },
	]);
});

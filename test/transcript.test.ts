// The session screen's items: what people and agents said, with a plugin's posts marked so the app keeps them out of
// the chat.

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

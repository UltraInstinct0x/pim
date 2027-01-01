// The session screen's items: what people and agents said, who sent each with the conversation or session a tap opens,
// with a plugin's posts marked so the app keeps them out of the chat, and a widget's send drawn as the widget and the
// value it sent.

import assert from "node:assert/strict";
import { it } from "node:test";
import { ConversationKey, InputAuthor } from "@earendil-works/pi-roam/v1/harness";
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
		{ kind: "input", id: "1", author: "Goku", mine: true, authorKind: "person", text: "Plan the garden", files: [] },
		{ kind: "input", id: "2", author: "Bots", mine: false, authorKind: "plugin", plugin: true, text: "A bot posted", files: [] },
		{ kind: "input", id: "3", author: "Chief", mine: false, authorKind: "agent", session: "s1", text: "From another session", files: [] },
	]);
});

it("names the sender's kind and the conversation or session a tap opens", () => {
	const items = itemsOf([
		said("1", { kind: "subagent", conversation: "42", name: "reviewer", outcome: "answered" }, "All good"),
		said("2", { kind: "subagent", conversation: "43", name: "scout", outcome: "failed" }, "Lost the trail"),
		said("3", { kind: "subagent", conversation: "44", name: "stopped", outcome: "stopped" }, "Stopped"),
		said("4", { kind: "conversation", conversation: "45", name: "sibling" }, "From a sibling"),
		said("5", { kind: "conversation", conversation: "46", name: "Chief", main: true }, "From the main agent"),
		said("6", { kind: "agent", session: "menu-1", name: "Chief" }, "From another session"),
		said("7", { kind: "plugin", plugin: "howaboua.bots", name: "Bots" }, "A bot posted"),
		// A kind this version doesn't know stays words with a sender: no kind, no conversation.
		said("8", { kind: "robot", conversation: "47", name: "Robo" }, "Who?"),
	]);
	assert.deepEqual(
		items.map((item) =>
			item.kind === "input"
				? [item.id, item.authorKind, item.conversation, item.session, item.outcome, item.mine]
				: item.kind,
		),
		[
			["1", "subagent", "42", undefined, "answered", false],
			["2", "subagent", "43", undefined, "failed", false],
			["3", "subagent", "44", undefined, "stopped", false],
			["4", "conversation", "45", undefined, undefined, false],
			["5", "conversation", "46", undefined, undefined, false],
			["6", "agent", undefined, "menu-1", undefined, false],
			["7", "plugin", undefined, undefined, undefined, false],
			["8", undefined, undefined, undefined, undefined, false],
		],
	);
});

it("leaves out a malformed sender record's fields that aren't one, never a throw", () => {
	const items = itemsOf([
		// Not a conversation key, and not an outcome: the app would ask for a conversation that cannot exist.
		said("1", { kind: "subagent", conversation: "../2", name: "x", outcome: "exploded" }, "A"),
		said("2", { kind: "conversation", conversation: 42, name: "y" }, "B"),
		said("3", { kind: "subagent", conversation: "0", name: "z", outcome: "answered" }, "C"),
		said("4", { kind: "agent", session: 7, name: "w" }, "D"),
	]);
	assert.deepEqual(items, [
		{ kind: "input", id: "1", author: "x", mine: false, authorKind: "subagent", text: "A", files: [] },
		{ kind: "input", id: "2", author: "y", mine: false, authorKind: "conversation", text: "B", files: [] },
		{ kind: "input", id: "3", author: "z", mine: false, authorKind: "subagent", outcome: "answered", text: "C", files: [] },
		{ kind: "input", id: "4", author: "w", mine: false, authorKind: "agent", text: "D", files: [] },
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
		{ kind: "input", id: "2", author: "Goku", mine: true, authorKind: "person", text: "<widget-send>{}</widget-send>", files: [] },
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
		items = itemsOf(records);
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

it("keeps an agent's session only when it is one route component the app can open", () => {
	const sessionOf = (session: string) => {
		const item = itemsOf([said("1", { kind: "agent", session, name: "Chief" }, "Hi")])[0];
		return item?.kind === "input" ? item.session : undefined;
	};
	assert.equal(sessionOf("menu-1"), "menu-1");
	assert.equal(sessionOf("01a2d1d7-e313-7499-9f0a-a9fb66c772ec"), "01a2d1d7-e313-7499-9f0a-a9fb66c772ec");
	for (const bad of ["", ".", "..", "a/b", "a\\b", "line\nbreak", "x".repeat(257)])
		assert.equal(sessionOf(bad), undefined, JSON.stringify(bad));
});

it("stays in step with the harness's sender schema", () => {
	type Variant = {
		properties: {
			kind: { const: string };
			conversation?: unknown;
			outcome?: { anyOf: readonly { const: string }[] };
		};
	};
	const variants = (InputAuthor as unknown as { anyOf: readonly Variant[] }).anyOf;
	// Every kind the harness writes is one the app keeps, with the fields its variant carries.
	assert.deepEqual(
		variants.map((variant) => variant.properties.kind.const).sort(),
		["agent", "conversation", "person", "plugin", "subagent"],
	);
	for (const [index, variant] of variants.entries()) {
		const kind = variant.properties.kind.const;
		const author = {
			kind,
			...(variant.properties.conversation === undefined ? {} : { conversation: "42" }),
			...(kind === "agent" ? { session: "menu-1" } : {}),
			...(variant.properties.outcome === undefined ? {} : { outcome: variant.properties.outcome.anyOf[0]?.const }),
			name: "scout",
		};
		const items = itemsOf([said(`k${index}`, author, "Hi")]);
		assert.deepEqual(
			items.map((item) => (item.kind === "input" ? item.authorKind : undefined)),
			[kind],
			`kind ${kind}`,
		);
	}
	// Every outcome the subagent variant carries is one the app keeps.
	const outcomes = variants.flatMap((variant) => variant.properties.outcome?.anyOf.map((one) => one.const) ?? []);
	assert.deepEqual(outcomes.toSorted(), ["answered", "failed", "stopped"]);
	for (const outcome of outcomes) {
		const items = itemsOf([said("o1", { kind: "subagent", conversation: "42", name: "scout", outcome }, "Hi")]);
		assert.equal(items[0].kind === "input" ? items[0].outcome : undefined, outcome);
	}
	// A conversation key is one the schema's shape accepts: the decimal text of an id, at most its length.
	const key = ConversationKey as unknown as { maxLength: number; pattern: string };
	const pattern = new RegExp(key.pattern);
	const keys = ["1", "42", "12345678901234567890", "0", "01", "../2", "1".repeat(21)];
	assert.notEqual(keys.filter((text) => pattern.test(text) && text.length <= key.maxLength).length, 0);
	for (const conversation of keys) {
		const items = itemsOf([
			said("c1", { kind: "subagent", conversation, name: "scout", outcome: "answered" }, "Hi"),
		]);
		assert.equal(
			items[0].kind === "input" ? items[0].conversation : undefined,
			pattern.test(conversation) && conversation.length <= key.maxLength ? conversation : undefined,
			`conversation key ${conversation}`,
		);
	}
});

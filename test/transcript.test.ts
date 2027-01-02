// The session screen's items: what people and agents said, who sent each with the conversation or session a tap opens
// (a bots plugin input stays marked so the app keeps it out of the chat), a routine's post, another plugin's entry as a
// quiet notice, and a widget's send drawn as the widget.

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

/** Another plugin's entry as Durable stores it: its kind and data, and optionally a model message. */
function entry(id: string, kind: string, data: unknown, model?: readonly unknown[]): EntryRecord {
	return { id, conversationId: "1", kind, data, ...(model === undefined ? {} : { model }) } as unknown as EntryRecord;
}

/** A drawn input entry as the harness stores it: the plugin's kind and data beside the author. */
function drawn(id: string, kind: string, author: unknown, drawnData: unknown, saidText = "what the app does"): EntryRecord {
	return {
		id,
		conversationId: "1",
		kind,
		data: { harness: "drawn", author, drawn: drawnData },
		model: [{ role: "user", content: [{ type: "text", text: "who:" }, { type: "text", text: saidText }], timestamp: 1 }],
	} as unknown as EntryRecord;
}

function system(id: string, kind: string, data: unknown, content: string): EntryRecord {
	return entry(id, kind, data, [{ role: "system", content, timestamp: 1 }]);
}

it("marks only the bots plugin's input, never a person's, an agent's or another plugin's; mine is only me", () => {
	const items = itemsOf(
		[
			said("1", { kind: "person", person: "p1", name: "Goku" }, "Plan the garden"),
			said("2", { kind: "plugin", plugin: "howaboua.bots", name: "Bots" }, "A bot posted"),
			said("3", { kind: "agent", session: "s1", name: "Chief" }, "From another session"),
			said("4", { kind: "plugin", plugin: "badlogic.automation", name: "Schedule: Morning" }, "Do the scheduled task"),
			said("5", { kind: "plugin", plugin: "howaboua.comms", name: "Comms" }, "From comms"),
			said("6", { kind: "plugin", plugin: "acme.polls", name: "Polls" }, "From another plugin"),
			said("7", { kind: "person", person: "p2", name: "Ann" }, "Another person's message"),
		],
		"p1",
	);
	assert.deepEqual(items, [
		{ kind: "input", at: 1, id: "1", author: "Goku", mine: true, authorKind: "person", text: "Plan the garden", files: [] },
		{ kind: "input", at: 1, id: "2", author: "Bots", mine: false, authorKind: "plugin", plugin: true, text: "A bot posted", files: [] },
		{ kind: "input", at: 1, id: "3", author: "Chief", mine: false, authorKind: "agent", session: "s1", text: "From another session", files: [] },
		// An automation's scheduled prompt and every other plugin's send are messages people see.
		{ kind: "input", at: 1, id: "4", author: "Schedule: Morning", mine: false, authorKind: "plugin", text: "Do the scheduled task", files: [] },
		{ kind: "input", at: 1, id: "5", author: "Comms", mine: false, authorKind: "plugin", text: "From comms", files: [] },
		{ kind: "input", at: 1, id: "6", author: "Polls", mine: false, authorKind: "plugin", text: "From another plugin", files: [] },
		// Another person's message is not mine.
		{ kind: "input", at: 1, id: "7", author: "Ann", mine: false, authorKind: "person", text: "Another person's message", files: [] },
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
		{ kind: "input", at: 1, id: "1", author: "x", mine: false, authorKind: "subagent", text: "A", files: [] },
		{ kind: "input", at: 1, id: "2", author: "y", mine: false, authorKind: "conversation", text: "B", files: [] },
		{ kind: "input", at: 1, id: "3", author: "z", mine: false, authorKind: "subagent", outcome: "answered", text: "C", files: [] },
		{ kind: "input", at: 1, id: "4", author: "w", mine: false, authorKind: "agent", text: "D", files: [] },
	]);
});

it("draws a routine's post from its own data, not the note the agent was sent", () => {
	const items = itemsOf([
		entry(
			"1",
			"howaboua.routines.post",
			{ name: "Morning brief", text: "Here is **today**", unread: { posts: [], earlier: 0 } },
			[{ role: "user", content: [{ type: "text", text: "who: Routine: Morning brief" }, { type: "text", text: "POSTED..." }], timestamp: 1 }],
		),
		// A post without words is not drawn.
		entry("2", "howaboua.routines.post", { name: "Empty", text: 5 }),
		// A post without a name of its own still says who it is from.
		entry("3", "howaboua.routines.post", { text: "Scheduled run" }),
		entry("4", "howaboua.routines.post", { name: "", text: "Scheduled again" }),
	]);
	assert.deepEqual(items, [
		{ kind: "input", id: "1", author: "Morning brief", mine: false, text: "Here is **today**", files: [] },
		{ kind: "input", id: "3", author: "Schedule", mine: false, text: "Scheduled run", files: [] },
		{ kind: "input", id: "4", author: "Schedule", mine: false, text: "Scheduled again", files: [] },
	]);
});

it("draws a bot's notices and its nod as quiet notices, and keeps its own input hidden", () => {
	const items = itemsOf([
		entry("1", "howaboua.bots.from-chat", {
			chat: "c1",
			name: "Garden",
			by: "Goku",
			before: [{ entry: 1, who: "Ana", text: "hi" }],
			lines: [{ entry: 2, who: "Sam", text: "there" }],
		}),
		entry("2", "howaboua.bots.from-chat", { chat: "c1", name: "Garden", lines: [] }),
		entry("3", "howaboua.bots.rest", { reason: "quiet" }),
		entry("4", "howaboua.bots.rest", { reason: "full" }),
		entry("5", "howaboua.bots.wake-up", {}),
		entry("6", "howaboua.bots.job", { title: "Dig the bed", why: "a message came" }),
		// Going on with it is no news.
		entry("7", "howaboua.bots.job", { title: "Dig the bed", why: "" }),
		entry("8", "howaboua.bots.told", { line: "made", name: "Digger" }),
		entry("9", "howaboua.bots.told", { line: "declined", name: "Digger" }),
		entry("10", "howaboua.bots.reaction", { bot: "s1", name: "Bot", emoji: "👍" }),
		// The bots plugin's own container input stays marked, as #3 hid it.
		drawn("11", "howaboua.bots.welcome", { kind: "plugin", plugin: "howaboua.bots", name: "Bots" }, {}, "This chat is a bot now."),
	]);
	assert.deepEqual(items, [
		{ kind: "notice", id: "1", icon: "bot", text: "Goku tagged me in Garden", detail: "Ana: hi\nSam: there" },
		{ kind: "notice", id: "2", icon: "bot", text: "Garden" },
		{ kind: "notice", id: "3", icon: "bot", text: "Nobody around. It takes some time for itself and starts fresh." },
		{ kind: "notice", id: "4", icon: "bot", text: "A lot was said. It writes itself a note and starts fresh." },
		{ kind: "notice", id: "5", icon: "bot", text: "Everybody has left, so it looks for something to do" },
		{ kind: "notice", id: "6", icon: "bot", text: "Working on: Dig the bed" },
		{ kind: "notice", id: "8", icon: "bot", text: "Digger is here now" },
		{ kind: "notice", id: "9", icon: "bot", text: "No bot called Digger" },
		{ kind: "notice", id: "10", icon: "bot", text: "Bot 👍" },
		{ kind: "input", at: 1, id: "11", author: "Bots", mine: false, authorKind: "plugin", plugin: true, text: "This chat is a bot now.", files: [] },
	]);
});

it("draws comms' context windows, checkpoints and board notices", () => {
	const items = itemsOf([
		// Every conversation starts in window 1: only a fresh one is news.
		system("1", "howaboua.comms.context-window", { number: 1 }, "window one"),
		system("2", "howaboua.comms.context-window", { number: 3 }, "Read your notes first."),
		system("3", "howaboua.context.advisory", { windowId: "w", level: 90, observedAt: 1 }, "Save your notes."),
		drawn("4", "howaboua.context.checkpoint-request", { kind: "plugin", plugin: "howaboua.comms", name: "Comms" }, { instructions: "Save the plan." }),
		entry("5", "howaboua.agents.board.notice", {
			posts: [
				{ author: "Ana", channel: "dev", preview: "first post" },
				{ author: "Ana", channel: "dev", preview: "second post" },
				{ author: "Sam", channel: "ops", preview: "third post" },
			],
		}),
		entry("6", "howaboua.agents.board.notice", null),
		drawn("7", "howaboua.agents.board.wake", { kind: "agent", session: "s1", name: "Ana" }, {
			posts: [{ author: "Sam", channel: "ops", preview: "wake post" }],
		}),
	]);
	assert.deepEqual(items, [
		{ kind: "notice", id: "2", icon: "comms", text: "Context window 3 · Notes and history", detail: "Read your notes first." },
		{ kind: "notice", id: "3", icon: "comms", text: "Checkpoint reminder", detail: "Save your notes." },
		{ kind: "notice", id: "4", icon: "comms", text: "Saving notes before compacting · Save the plan." },
		{ kind: "notice", id: "5", icon: "comms", text: "Board update · Ana in #dev · Sam in #ops", detail: "first post\nsecond post\nthird post" },
		{ kind: "notice", id: "6", icon: "comms", text: "Board update" },
		{ kind: "notice", id: "7", icon: "comms", text: "Board update · Sam in #ops", detail: "wake post" },
	]);
});

it("draws a coordinator's report under its thread's name", () => {
	const author = { kind: "plugin", plugin: "badlogic.coordinator", name: "Fix login" };
	const items = itemsOf([
		drawn("1", "badlogic.coordinator.report", author, {
			thread: "s1",
			outcome: "answered",
			text: "# Fixed login\n\nDetails **here**.",
			made: [{ thing: "t1", kind: "doc", name: "Plan" }],
		}),
		drawn("2", "badlogic.coordinator.report", author, { thread: "s1", outcome: "failed", text: "ran out" }),
		drawn("3", "badlogic.coordinator.report", author, { thread: "s1", outcome: "missed", text: "" }),
		drawn("4", "badlogic.coordinator.report", author, { thread: "s1", outcome: "answered", text: "" }),
	]);
	assert.deepEqual(items, [
		{ kind: "notice", id: "1", icon: "report", title: "Fix login", text: "Fixed login", detail: "# Fixed login\n\nDetails **here**." },
		{ kind: "notice", id: "2", icon: "report", title: "Fix login", text: "It failed.", detail: "ran out", tone: "warning" },
		{ kind: "notice", id: "3", icon: "report", title: "Fix login", text: "Something happened here unseen. The coordinator reads up on it." },
		{ kind: "notice", id: "4", icon: "report", title: "Fix login", text: "Done, without a word." },
	]);
});

it("draws a live voice call's notices, turns and handover", () => {
	const items = itemsOf([
		entry("1", "howaboua.live-voice.call", { state: "active", name: "Goku" }),
		entry("2", "howaboua.live-voice.call", { state: "active", name: "Goku", from: "Desk call" }),
		entry("3", "howaboua.live-voice.call", { state: "ended", name: "Goku", from: "Desk call" }),
		entry("4", "howaboua.live-voice.turn", { role: "user", name: "Goku", text: "Turn on the lights" }),
		entry("5", "howaboua.live-voice.turn", { role: "assistant", name: "Pi", text: "Done." }),
		drawn("6", "howaboua.live-voice.request", { kind: "plugin", plugin: "howaboua.live-voice", name: "Voice" }, { text: "Turn on the lights" }),
		// The tail and the call's own records stay out: the page draws nothing for them.
		entry("7", "howaboua.live-voice.tail", null),
	]);
	assert.deepEqual(items, [
		{ kind: "notice", id: "1", icon: "voice", text: "Goku started a voice call" },
		{ kind: "notice", id: "2", icon: "voice", text: "Goku was passed here from Desk call" },
		{ kind: "notice", id: "3", icon: "voice", text: "Goku’s voice call ended" },
		{ kind: "notice", id: "4", icon: "voice", text: "Goku, on the call: Turn on the lights" },
		{ kind: "notice", id: "5", icon: "voice", text: "Voice: Done." },
		{ kind: "notice", id: "6", icon: "voice", text: "Asked by voice", detail: "Turn on the lights" },
	]);
});

it("draws a reaction's short line and the commands whose instructions were loaded", () => {
	const items = itemsOf([
		drawn("1", "howaboua.reactions.immediate", { kind: "person", person: "p1", name: "Goku" }, {
			content: "Reaction: OK",
			selectionIds: ["a"],
			shown: "👍 OK",
		}),
		// An older entry has no `shown`: the page takes what came after the last ": ".
		entry("2", "howaboua.reactions.immediate", { content: "Reaction: Push", selectionIds: ["b"] }),
		entry("3", "howaboua.reactions.delivery", { selectionIds: ["a"] }),
		entry("4", "howaboua.ask.command-instructions", { commands: ["grill", "fold"] }, [
			{ role: "system", content: "instructions", timestamp: 1 },
		]),
		// No ": " at all: the whole content is the line, not everything after its first character.
		entry("5", "howaboua.reactions.immediate", { content: "OK" }),
	]);
	assert.deepEqual(items, [
		{ kind: "notice", id: "1", icon: "reaction", text: "👍 OK" },
		{ kind: "notice", id: "2", icon: "reaction", text: "Push" },
		{ kind: "notice", id: "4", icon: "ask", text: "Loaded instructions for /grill, /fold" },
		{ kind: "notice", id: "5", icon: "reaction", text: "OK" },
	]);
});

it("treats a plugin's stored notice data as a trust boundary: bounded, never a throw", () => {
	const records: EntryRecord[] = [
		entry("1", "howaboua.bots.from-chat", null),
		entry("2", "howaboua.bots.from-chat", { name: 7 }),
		entry("3", "howaboua.bots.from-chat", { name: "Chat", lines: [null, { who: 1, text: "x" }, { who: "A", text: "hello" }] }),
		entry("4", "howaboua.bots.rest", { reason: "other" }),
		entry("5", "howaboua.bots.job", { title: 1, why: "yes" }),
		entry("6", "howaboua.comms.context-window", { number: "3" }),
		entry("7", "howaboua.comms.context-window", { number: 2.5 }),
		entry("8", "howaboua.agents.board.notice", { posts: [null, { author: 1, channel: "#", preview: "x" }, { author: "a", channel: "b", preview: "p" }] }),
		entry("9", "badlogic.coordinator.report", null),
		entry("10", "howaboua.reactions.immediate", { content: 5 }),
		entry("11", "howaboua.ask.command-instructions", { commands: [1, "fold", ""] }),
		entry("12", "howaboua.routines.post", { name: "x", text: 5 }),
		// Very long fields are cut to what a notice keeps.
		entry("13", "howaboua.bots.from-chat", {
			name: "n".repeat(5_000),
			lines: [{ who: "a", text: "b".repeat(20_000) }],
		}),
	];
	let items: ReturnType<typeof itemsOf> = [];
	assert.doesNotThrow(() => {
		items = itemsOf(records);
	});
	assert.deepEqual(
		items.filter((item) => item.kind !== "notice").length,
		0,
	);
	const notices = items.filter((item) => item.kind === "notice");
	assert.equal(notices.length, 4);
	for (const notice of notices) {
		assert.ok(notice.text.length <= 1_000);
		assert.ok(notice.title === undefined || notice.title.length <= 256);
		assert.ok(notice.detail === undefined || notice.detail.length <= 8_000);
	}
	// The valid pieces among the broken entries still draw.
	assert.deepEqual(
		notices.map((notice) => notice.id),
		["3", "8", "11", "13"],
	);
	assert.deepEqual(notices.find((notice) => notice.id === "3")?.detail, "A: hello");
	assert.deepEqual(notices.find((notice) => notice.id === "8")?.text, "Board update · a in #b");
	assert.deepEqual(notices.find((notice) => notice.id === "11")?.text, "Loaded instructions for /fold");
	const cut = notices.find((notice) => notice.id === "13");
	assert.ok(cut !== undefined && cut.text.endsWith("…") && cut.detail?.endsWith("…"));
});

it("reads an adversarial coordinator report in linear time, bounded, and names only its first commands", () => {
	const report = (id: string, text: string): EntryRecord =>
		drawn(id, "badlogic.coordinator.report", { kind: "agent", session: "s1", name: "Fix login" }, { thread: "s1", outcome: "answered", text });
	const manyCommands = Array.from({ length: 10_000 }, (_, i) => `c${i + 1}`);
	const started = performance.now();
	const items = itemsOf([
		report("1", "[".repeat(100_000)),
		report("2", "_a ".repeat(30_000)),
		report("3", "[a".repeat(50_000)),
		report("4", "*x ".repeat(25_000)),
		report("5", "Fixed **login** [here](https://example.com/a) _now_"),
		entry("6", "howaboua.ask.command-instructions", { commands: manyCommands }),
		entry("7", "howaboua.ask.command-instructions", { commands: Array.from({ length: 20 }, () => "x".repeat(10_000)) }),
	]);
	const elapsed = performance.now() - started;
	assert.ok(elapsed < 500, `itemsOf took ${elapsed.toFixed(0)} ms on adversarial input`);
	const notices = items.filter((item) => item.kind === "notice");
	assert.equal(notices.length, 7);
	const [brackets, underscored, links, stars, markdown, commands, longNames] = notices;
	// No letters at all: the card falls back, and the detail is cut to what a notice keeps.
	assert.deepEqual(brackets, {
		kind: "notice",
		id: "1",
		icon: "report",
		title: "Fix login",
		text: "Done, without a word.",
		detail: `${"[".repeat(7_999)}…`,
	});
	assert.ok(underscored?.kind === "notice" && underscored.text.startsWith("_a _a ") && underscored.text.length === 200 && underscored.text.endsWith("…"));
	assert.ok(links?.kind === "notice" && links.text.startsWith("[a[a") && links.text.length === 200 && links.text.endsWith("…"));
	assert.ok(stars?.kind === "notice" && stars.text.startsWith("*x *x ") && stars.text.length === 200 && stars.text.endsWith("…"));
	// Ordinary markdown still reads as words.
	assert.deepEqual(markdown, {
		kind: "notice",
		id: "5",
		icon: "report",
		title: "Fix login",
		text: "Fixed login here now",
		detail: "Fixed **login** [here](https://example.com/a) _now_",
	});
	// A huge command list names only its first 20.
	assert.ok(commands?.kind === "notice");
	assert.equal(commands.text, `Loaded instructions for ${manyCommands.slice(0, 20).map((name) => `/${name}`).join(", ")}`);
	// Even 20 very long names stay one bounded line.
	assert.ok(longNames?.kind === "notice" && longNames.text.length <= 1_000 && longNames.text.endsWith("…"));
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
		{ kind: "input", at: 1, id: "2", author: "Goku", mine: true, authorKind: "person", text: "<widget-send>{}</widget-send>", files: [] },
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

// Custom request forms without a server: which request types get a native form, what the form says, how the app's
// answer is checked, and which JSON each plugin's request expects back. The server test proves the same path settles
// a real request type through Pi's Request.answer.

import assert from "node:assert/strict";
import { it } from "node:test";
import { applyModel, firstOffered } from "../profiles.ts";
import { formOf, parseFormAnswer, rawAnswerOf } from "../forms.ts";

it("maps howaboua.ask's prompts and choices to an ask form", () => {
	const form = formOf(
		"howaboua.ask.questions",
		{
			handoff: false,
			allowOther: true,
			prompts: [
				{ title: "Which wood?", body: "For the beds", multiple: false, choices: [{ label: "Larch", description: "Durable" }, { label: "Oak" }] },
				{ title: "Notes?", body: "", multiple: true, choices: [] },
			],
		},
		true,
	);
	assert.deepEqual(form, {
		form: {
			kind: "ask",
			canAnswer: true,
			handoff: false,
			allowOther: true,
			prompts: [
				{ title: "Which wood?", body: "For the beds", multiple: false, choices: [{ label: "Larch", description: "Durable" }, { label: "Oak" }] },
				{ title: "Notes?", multiple: true, choices: [] },
			],
			submit: "Submit",
			decline: "Decline",
		},
	});
	// A handoff says so on the button (as the plugin's own form does).
	assert.equal(
		(formOf("howaboua.ask.questions", { handoff: true, allowOther: false, prompts: [{ title: "Done?", multiple: false, choices: [{ label: "Done" }, { label: "Could not complete" }] }] }, true)?.form as { submit: string }).submit,
		"Resume agent",
	);
});

it("leaves an unknown or malformed request to Pi Roam", () => {
	assert.equal(formOf("acme.unknown", { anything: true }, true), undefined);
	assert.equal(formOf("howaboua.ask.questions", { prompts: [] }, true), undefined);
	assert.equal(formOf("howaboua.ask.questions", { prompts: [{ title: "One", choices: "no" }] }, true), undefined);
	assert.equal(formOf("badlogic.discord.post", { connector: "c" }, true), undefined);
});

it("maps routines' suggestion, bots' question and idea, and a Discord post to their forms", () => {
	assert.deepEqual(
		formOf("howaboua.routines.suggestion", { name: "Morning", schedule: "Every day at 8", why: "Check", prompt: "Summarize", script: "" }, true),
		{
			form: {
				kind: "confirm",
				canAnswer: true,
				details: [
					{ label: "Schedule", text: "Every day at 8" },
					{ label: "Tells the agent", text: "Summarize" },
				],
				submit: "Start it",
				decline: "No thanks",
			},
		},
	);
	assert.deepEqual(formOf("howaboua.bots.question", { job: "1", title: "Trip", question: "Which hotel?" }, true), {
		form: { kind: "text", canAnswer: true, details: [], placeholder: "Your answer", submit: "Send", decline: "Go on without me" },
	});
	assert.deepEqual(formOf("howaboua.bots.new-bot", { name: "Scout", about: "Watches CI" }, false), {
		form: {
			kind: "confirm",
			canAnswer: false,
			details: [{ label: "Bot", text: "Scout" }, { label: "About", text: "Watches CI" }],
			submit: "Make it",
			decline: "No thanks",
		},
	});
	const post = formOf(
		"badlogic.discord.post",
		{
			connector: "c1",
			bot: "Pim",
			serverName: "Garden",
			channel: "123",
			channelName: "general",
			parentName: "thread",
			replyTo: { message: "42", author: "Ann", text: "hi" },
			text: "Hello",
			names: [],
		},
		true,
	);
	assert.deepEqual(post, {
		question: "Post to #general in thread (Garden)",
		form: {
			kind: "edit",
			canAnswer: true,
			details: [
				{ text: "It appears as the bot Pim, not as you." },
				{ label: "In reply to Ann:", text: "hi" },
			],
			text: "Hello",
			submit: "Post",
			decline: "Decline",
		},
	});
});

it("parses only the app's form answers", () => {
	assert.deepEqual(parseFormAnswer({ kind: "ask", responses: [{ selections: ["Larch"], comment: "Good" }, { selections: [], other: "" }] }), {
		kind: "ask",
		responses: [{ selections: ["Larch"], comment: "Good" }, { selections: [], other: "" }],
	});
	assert.deepEqual(parseFormAnswer({ kind: "text", text: "The Grand" }), { kind: "text", text: "The Grand" });
	assert.deepEqual(parseFormAnswer({ kind: "confirm" }), { kind: "confirm" });
	assert.deepEqual(parseFormAnswer({ kind: "edit", text: "Edited" }), { kind: "edit", text: "Edited" });
	for (const bad of [undefined, null, [], { kind: "other" }, { kind: "text" }, { kind: "ask", responses: [{}] }, { kind: "ask", responses: [{ selections: [1] }] }]) {
		assert.throws(() => parseFormAnswer(bad), /ios:/);
	}
});

it("maps form answers to each request type's own answer shape", () => {
	assert.deepEqual(rawAnswerOf("howaboua.ask.questions", {}, parseFormAnswer({ kind: "ask", responses: [{ selections: ["Larch"] }] })), {
		responses: [{ selections: ["Larch"] }],
	});
	assert.deepEqual(rawAnswerOf("howaboua.bots.question", {}, parseFormAnswer({ kind: "text", text: "The Grand" })), { text: "The Grand" });
	assert.deepEqual(rawAnswerOf("howaboua.routines.suggestion", {}, parseFormAnswer({ kind: "confirm" })), {});
	assert.deepEqual(rawAnswerOf("howaboua.bots.new-bot", {}, parseFormAnswer({ kind: "confirm" })), {});
	const draft = { connector: "c1", channel: "123", replyTo: { message: "42", author: "Ann", text: "hi" }, text: "Hello" };
	assert.deepEqual(rawAnswerOf("badlogic.discord.post", draft, parseFormAnswer({ kind: "edit", text: "Edited" })), {
		connector: "c1",
		channel: "123",
		replyTo: "42",
		text: "Edited",
	});
	assert.deepEqual(rawAnswerOf("badlogic.discord.post", { connector: "c1", channel: "123", text: "Hello" }, parseFormAnswer({ kind: "edit", text: "Edited" })), {
		connector: "c1",
		channel: "123",
		text: "Edited",
	});
	assert.throws(() => rawAnswerOf("howaboua.routines.suggestion", {}, parseFormAnswer({ kind: "text", text: "x" })), /ios:/);
	assert.throws(() => rawAnswerOf("howaboua.bots.question", {}, parseFormAnswer({ kind: "confirm" })), /ios:/);
	assert.throws(() => rawAnswerOf("badlogic.discord.post", {}, parseFormAnswer({ kind: "edit", text: "x" })), /ios:/);
});

it("applies a profile's model and thinking level over the session's default", () => {
	const rows = [
		{
			provider: "p1",
			name: "Provider",
			providerName: "P",
			models: [
				{ model: "plain", name: "Plain", reasoning: false, thinkingLevels: ["off"], contextWindow: 1, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } },
				{ model: "think", name: "Think", reasoning: true, thinkingLevels: ["off", "medium", "high"], contextWindow: 1, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } },
			],
		},
	];
	const base = { id: "p", name: "P", description: "", rolePrompt: "r", main: true, subagent: false, context: "fresh" as const, policy: "allow-switch" as const, enabled: true };
	assert.deepEqual(applyModel({ ...base, model: { provider: "p1", model: "think" }, thinking: "high" }, { provider: "p1", model: "plain", thinking: "off" }, rows as never), {
		provider: "p1",
		model: "think",
		thinking: "high",
	});
	assert.deepEqual(applyModel({ ...base, model: { provider: "p1", model: "plain" } }, { provider: "p1", model: "think", thinking: "high" }, rows as never), {
		provider: "p1",
		model: "plain",
		thinking: "off",
	});
	assert.deepEqual(applyModel(base, { provider: "p1", model: "plain", thinking: "off" }, rows as never), { provider: "p1", model: "plain", thinking: "off" });
	assert.throws(() => applyModel({ ...base, model: { provider: "p1", model: "missing" } }, null, rows as never), /not available here/);
	assert.throws(() => applyModel({ ...base, model: { provider: "p1", model: "plain" }, thinking: "high" }, null, rows as never), /thinking levels/);
	assert.deepEqual(firstOffered(rows as never), { provider: "p1", model: "plain", thinking: "medium" });
	assert.equal(firstOffered([]), null);
});

// The parity routes end to end: custom request forms listed for the app and answered through each request type's own
// answer schema, and a session started in Pim bound to the Agent Profiles default (or the requested profile). A real
// Pi Roam server runs this plugin beside test plugins registering the installed plugins' request types and contracts.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, it } from "node:test";
import { fileURLToPath } from "node:url";
import {
	BACKGROUND_CONTEXT as context,
	type Ctx,
	type PiRoamPrincipal,
	type SessionId,
	until,
	Workspace,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { ROOT_MAIN, SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
import { OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import {
	agentAsks,
	ids,
	owner as machineOwner,
	type PagePerson,
	TEST_MODEL_PROVIDER,
	type TestServer,
	testModelProvider,
	testServer,
	within,
} from "@earendil-works/pi-roam/v1/testing";
import { SessionBindings } from "./fixtures/profiles/contract.ts";
import {
	AskRequest,
	BotQuestion,
	DiscordPost,
	NewBot,
	Suggestion,
} from "./fixtures/requests/contract.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));
const REQUESTS = fileURLToPath(new URL("./fixtures/requests/", import.meta.url));
const PROFILES = fileURLToPath(new URL("./fixtures/profiles/", import.meta.url));

let t: TestServer;
let owner: PagePerson;
let plugin: string;

beforeEach(async () => {
	plugin = await mkdtemp(join(tmpdir(), "ios-parity-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(plugin, name));
	t = await testServer({ plugins: [plugin, REQUESTS, PROFILES, TEST_MODEL_PROVIDER] }, context);
	owner = await machineOwner(t, context);
	await script(["Hello from Pi."]);
});

async function script(answers: readonly string[]): Promise<void> {
	const pi: WorkspaceId = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
	const provider = await testModelProvider(t, { workspace: pi, by: owner, script: answers }, context);
	const one = await t.host.get(OneThing, { kind: SessionDefaultsKind.name }, context);
	const defaults = await until(one.thing, (id) => id !== "", within("Pi's session defaults", context));
	await as(owner, async (ctx) => {
		const ref = await ctx.get(SessionDefaultsKind.contract, { workspace: pi, thing: ids.thing(defaults, SessionDefaultsKind) });
		await withTicks(ref, "edit")!.setFields({ model: { provider, model: ids.model("faux-1"), thinking: "off" } }, ctx);
	});
}

afterEach(async () => {
	await t?.close(context);
	await rm(plugin, { recursive: true, force: true });
});

async function as<T>(who: PagePerson, fn: (ctx: Ctx<PiRoamPrincipal>) => Promise<T>): Promise<T> {
	return (await t.client(who, context)).root(fn, context);
}

const base = () => `http://127.0.0.1:${t.port}`;

async function ask(token: string | undefined, method: string, path: string, body?: unknown) {
	const answer = await fetch(`${base()}/x/khosla.ios/${path}`, {
		method,
		headers: {
			"content-type": "application/json",
			...(token === undefined ? {} : { authorization: `Bearer ${token}` }),
		},
		...(body === undefined ? {} : { body: JSON.stringify(body) }),
	});
	// biome-ignore lint/suspicious/noExplicitAny: a test reads the wire
	return { status: answer.status, json: (await answer.json().catch(() => null)) as any };
}

async function started(token: string, body: Record<string, unknown>): Promise<string> {
	const made = await ask(token, "POST", "sessions", { requestId: "a", ...body });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	return made.json.id;
}

async function waiting(token: string, id: string) {
	const home = await ask(token, "GET", "home");
	assert.equal(home.status, 200, JSON.stringify(home.json));
	const row = home.json.questions.find((question: { id: string }) => question.id === id);
	assert.ok(row, `question ${id} in ${JSON.stringify(home.json.questions)}`);
	return row;
}

it("lists howaboua.ask's questions as a typed form and answers through the request's own schema", async () => {
	const token = t.token(owner);
	const session = await started(token, { name: "Garden" });
	const id = await agentAsks(
		t.host,
		session as SessionId,
		AskRequest,
		{
			input: {
				handoff: false,
				allowOther: true,
				prompts: [
					{ title: "Which wood?", body: "For the beds", multiple: false, choices: [{ label: "Larch", description: "Durable" }, { label: "Oak" }] },
					{ title: "Notes?", multiple: true, choices: [{ label: "Fast" }, { label: "Cheap" }] },
				],
			},
			why: "For the beds",
		},
		context,
	);
	const row = await waiting(token, id);
	const { at: _at, place: _place, ...shown } = row;
	assert.equal(typeof row.place, "string");
	assert.deepEqual(shown, {
		id,
		session,
		question: "Which wood? (+1)",
		why: "For the beds",
		choices: null,
		answerable: false,
		form: {
			kind: "ask",
			canAnswer: true,
			handoff: false,
			allowOther: true,
			prompts: [
				{ title: "Which wood?", body: "For the beds", multiple: false, choices: [{ label: "Larch", description: "Durable" }, { label: "Oak" }] },
				{ title: "Notes?", multiple: true, choices: [{ label: "Fast" }, { label: "Cheap" }] },
			],
			submit: "Submit",
			decline: "Decline",
		},
	});
	const answer = (form: unknown) => ask(token, "POST", `questions/${id}/answer`, { form });
	// The request type refuses a selection it didn't offer.
	assert.equal(
		(await answer({ kind: "ask", responses: [{ selections: ["Pine"] }, { selections: ["Fast"] }] })).status,
		400,
	);
	// A wrong form kind is refused before reaching Pi.
	assert.equal((await answer({ kind: "confirm" })).status, 400);
	assert.equal(
		(await answer({ kind: "ask", responses: [{ selections: ["Larch"], comment: "Good" }, { selections: ["Fast", "Cheap"] }] })).status,
		200,
		JSON.stringify(t.errors),
	);
	assert.deepEqual((await ask(token, "GET", "home")).json.questions, []);
	// Settled: a second answer is refused.
	assert.equal(
		(await answer({ kind: "ask", responses: [{ selections: ["Larch"] }, { selections: ["Fast"] }] })).status,
		400,
	);
});

it("lists routines', bots' and Discord requests as typed forms and answers them", async () => {
	const token = t.token(owner);
	const session = await started(token, { name: "Desk" });
	const raise = async <I>(type: Parameters<typeof agentAsks<I, never>>[2], input: I, why: string) =>
		agentAsks(t.host, session as SessionId, type, { input, why }, context);
	const answer = (id: string, form: unknown) => ask(token, "POST", `questions/${id}/answer`, { form });

	const suggestion = await raise(
		Suggestion,
		{ name: "Morning brief", schedule: "Every day at 8", why: "Keep me posted", prompt: "Summarize the garden", script: "" },
		"Keep me posted",
	);
	assert.deepEqual((await waiting(token, suggestion)).form, {
		kind: "confirm",
		canAnswer: true,
		details: [
			{ label: "Schedule", text: "Every day at 8" },
			{ label: "Tells the agent", text: "Summarize the garden" },
		],
		submit: "Start it",
		decline: "No thanks",
	});
	assert.equal((await answer(suggestion, { kind: "text", text: "no" })).status, 400);
	assert.equal((await answer(suggestion, { kind: "confirm" })).status, 200);

	const question = await raise(BotQuestion, { job: "j1", title: "Trip", question: "Which hotel?" }, "Which hotel?");
	const shown = await waiting(token, question);
	assert.equal(shown.question, 'Answer about "Trip"');
	assert.equal(shown.why, "Which hotel?");
	assert.deepEqual(shown.form, {
		kind: "text",
		canAnswer: true,
		details: [],
		placeholder: "Your answer",
		submit: "Send",
		decline: "Go on without me",
	});
	assert.equal((await answer(question, { kind: "text", text: "The Grand" })).status, 200);

	const idea = await raise(NewBot, { name: "Scout", about: "Watches CI" }, "It would watch CI");
	assert.deepEqual((await waiting(token, idea)).form, {
		kind: "confirm",
		canAnswer: true,
		details: [{ label: "Bot", text: "Scout" }, { label: "About", text: "Watches CI" }],
		submit: "Make it",
		decline: "No thanks",
	});
	assert.equal((await answer(idea, { kind: "confirm" })).status, 200);

	const post = await raise(
		DiscordPost,
		{
			connector: "c1",
			bot: "Pim",
			serverName: "Garden",
			channel: "123",
			channelName: "general",
			parentName: "thread",
			replyTo: { message: "42", author: "Ann", text: "hi" },
			text: "Hello there",
			names: [],
		},
		"Post the update",
	);
	const postRow = await waiting(token, post);
	assert.equal(postRow.question, "Post to #general in thread (Garden)");
	assert.deepEqual(postRow.form, {
		kind: "edit",
		canAnswer: true,
		details: [
			{ text: "It appears as the bot Pim, not as you." },
			{ label: "In reply to Ann:", text: "hi" },
		],
		text: "Hello there",
		submit: "Post",
		decline: "Decline",
	});
	assert.equal((await answer(post, { kind: "edit", text: "  " })).status, 400);
	assert.equal((await answer(post, { kind: "edit", text: "Hello edited" })).status, 200);
	assert.deepEqual((await ask(token, "GET", "home")).json.questions, []);
});

it("binds the workspace's default profile to a session started in Pim, and a named one when asked", async () => {
	const token = t.token(owner);
	const bindings = async (session: string) =>
		as(owner, async (ctx) => {
			const ref = await ctx.get(SessionBindings, { session: session as SessionId });
			return ref.bindings.value;
		});
	const first = await started(token, { name: "Default role" });
	const [bound] = await bindings(first);
	assert.equal(bound?.conversation, ROOT_MAIN);
	assert.equal(bound?.profile?.id, "developer");
	assert.equal(bound?.profile?.rolePrompt, "You are a developer.");
	assert.equal(bound?.revision, 1);
	assert.deepEqual(bound?.history.map(({ name }) => name), ["Developer"]);
	assert.deepEqual(bound?.baseline, { provider: bound?.baseline?.provider, model: "faux-1", thinking: "off" });
	// The session answers with the profile bound: it starts and replies.
	const sent = await started(token, { name: "With text", text: "Hi", requestId: "b" });
	const [withText] = await bindings(sent);
	assert.equal(withText?.profile?.id, "developer");

	const picked = await started(token, { name: "Picked role", profile: "reviewer" });
	const [chosen] = await bindings(picked);
	assert.equal(chosen?.profile?.id, "reviewer");
	assert.equal(chosen?.profile?.rolePrompt, "You are a reviewer.");
	assert.deepEqual(chosen?.history.map(({ name }) => name), ["Code Reviewer"]);

	const before = (await ask(token, "GET", "home")).json.sessions.length;
	const refused = await ask(token, "POST", "sessions", { name: "No such", profile: "ghost", requestId: "c" });
	assert.equal(refused.status, 400);
	assert.equal((await ask(token, "GET", "home")).json.sessions.length, before);
});

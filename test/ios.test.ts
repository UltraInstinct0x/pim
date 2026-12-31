// The routes end to end: a real Pi Roam server with this plugin and a faux model, driven over HTTP as the app does.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { afterEach, beforeEach, it } from "node:test";
import { fileURLToPath } from "node:url";
import {
	BACKGROUND_CONTEXT as context,
	type Ctx,
	type PiRoamPrincipal,
	Request,
	type RequestId,
	type SessionId,
	until,
	Workspace,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import { makeWorkspace, OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import { DocumentKind } from "@earendil-works/pi-roam/v1/markdown-documents";
import { SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
import { MySignIns } from "@earendil-works/pi-roam/v1/sign-in";
import {
	agentAsks,
	callAnswer,
	ids,
	owner as machineOwner,
	type PagePerson,
	person,
	TEST_MODEL_PROVIDER,
	type TestServer,
	testModelProvider,
	testServer,
	within,
} from "@earendil-works/pi-roam/v1/testing";

import { AskRequest } from "./fixtures/ask/request.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));
/** The Ask plugin's request type, stood in for by a fixture: howaboua.ask.questions. */
const ASK = fileURLToPath(new URL("./fixtures/ask/", import.meta.url));

let t: TestServer;
let owner: PagePerson;
let plugin: string;

beforeEach(async () => {
	// A folder of its own: a test server refuses a plugin with Pi Roam's own plugins below it (`node_modules`).
	plugin = await mkdtemp(join(tmpdir(), "ios-plugin-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(plugin, name));
	t = await testServer({ plugins: [plugin, ASK, TEST_MODEL_PROVIDER] }, context);
	owner = await machineOwner(t, context);
	await script(["Hello from Pi.", "Again."]);
});

/** New sessions in Pi start on a model answering `answers`, one per request, the last again and again. */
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

/** Asks a route, with `token` when given; its status and JSON. */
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

/** Session `id` once its agent answered `count` times and rests. */
async function answered(token: string, id: string, count: number) {
	for (let tries = 0; tries < 100; tries++) {
		const { json } = await ask(token, "GET", `sessions/${id}`);
		const answers = json.items.filter((item: { kind: string }) => item.kind === "answer");
		if (answers.length >= count && !json.working) return json;
		await new Promise((resolve) => setTimeout(resolve, 100));
	}
	throw new Error(`no ${count} answers`);
}

it("signs in with a device link, starts a session, reads its answer and writes on", async () => {
	const { url } = await as(owner, async (ctx) => (await ctx.get(MySignIns, {})).linkDevice({ origin: base() }, ctx));
	const link = new URL(url);
	const signedIn = await fetch(`${base()}${link.pathname}`, {
		method: "POST",
		headers: { "content-type": "application/json" },
		body: JSON.stringify({ token: link.hash.slice(1) }),
	});
	const { token } = (await signedIn.json()) as { token: string };
	const made = await ask(token, "POST", "sessions", { text: "Plan the garden", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const first = await answered(token, made.json.id, 1);
	assert.deepEqual(
		first.items.map((item: { kind: string; text: string }) => [item.kind, item.text]),
		[
			["input", "Plan the garden"],
			["answer", "Hello from Pi."],
		],
	);
	assert.equal(first.items[0].mine, true);
	assert.equal(first.failure, "");
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/messages`, { text: "And?", requestId: "b" })).status, 200);
	// The same request again (a retry on a bad connection) is taken once.
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/messages`, { text: "And?", requestId: "b" })).status, 200);
	const second = await answered(token, made.json.id, 2);
	assert.equal(second.items.filter((item: { text: string }) => item.text === "And?").length, 1);
	const at = second.items.at(-1).at;
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/read`, { at: at - 1 })).status, 200);
	const row = async () => {
		const { status, json } = await ask(token, "GET", "home");
		assert.equal(status, 200, JSON.stringify([json, t.errors]));
		return json.sessions.find((it: { id: string }) => it.id === made.json.id);
	};
	assert.equal((await row()).unread, true);
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/read`, { at })).status, 200);
	assert.equal((await row()).unread, false);
	// An older mark after a newer one is no error.
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/read`, { at: 1 })).status, 200);
});

it("lets nobody in without a sign-in, and shows a person without a role nothing", async () => {
	const token = t.token(owner);
	const made = await ask(token, "POST", "sessions", { text: "Private plans", requestId: "a" });
	await answered(token, made.json.id, 1);
	assert.equal((await ask(undefined, "GET", "home")).status, 401);
	assert.equal((await ask("nonsense", "GET", `sessions/${made.json.id}`)).status, 401);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	const seen = await ask(stranger, "GET", "home");
	assert.ok(seen.status === 403 || seen.json.sessions.length === 0, JSON.stringify(seen));
	assert.equal((await ask(stranger, "GET", `sessions/${made.json.id}`)).status, 403);
	assert.equal(
		(await ask(stranger, "POST", `sessions/${made.json.id}/messages`, { text: "Hi", requestId: "x" })).status,
		403,
	);
});

it("lists a project's sessions with their place, and starts one there", async () => {
	const token = t.token(owner);
	const garden = await t.host.root(async (ctx) => {
		const things = await ctx.get(Things, {});
		const by = { kind: "person", person: owner.person } as const;
		const input = { folder: ids.folder(plugin) };
		return (await makeWorkspace(things, Project, { workspace: await things.pi({}, ctx), name: "Garden", input, by }, ctx))
			.workspace;
	}, context);
	const made = await ask(token, "POST", "sessions", { place: garden, text: "Water the beds", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const { json } = await ask(token, "GET", "home");
	assert.deepEqual(json.places, [{ id: garden, name: "Garden" }]);
	assert.deepEqual(json.sessions[0].place, { id: garden, name: "Garden" });
	await answered(token, made.json.id, 1);
});

it("waits for a change of what the app has seen, and sends only what changed", async () => {
	const token = t.token(owner);
	const made = await ask(token, "POST", "sessions", { text: "Plan", requestId: "a" });
	const { versions } = await answered(token, made.json.id, 1);
	const path = `sessions/${made.json.id}?${new URLSearchParams(versions)}`;
	let back = false;
	const waiting = ask(token, "GET", path).finally(() => (back = true));
	await new Promise((resolve) => setTimeout(resolve, 400));
	assert.equal(back, false, "answered with nothing new");
	await ask(token, "POST", `sessions/${made.json.id}/messages`, { text: "More", requestId: "b" });
	const { status, json } = await waiting;
	assert.equal(status, 200);
	assert.notDeepEqual(json.versions, versions);
	const old = await ask(token, "GET", `sessions/${made.json.id}?${new URLSearchParams({ ...versions, live: "old" })}`);
	assert.equal(old.status, 200);
	await answered(token, made.json.id, 2);
	const now = (await ask(token, "GET", `sessions/${made.json.id}`)).json.versions;
	const same = await ask(token, "GET", `sessions/${made.json.id}?${new URLSearchParams({ ...now, live: "old" })}`);
	assert.equal(same.json.items, null);
});

it("makes a space with a folder, and archives a session", async () => {
	const token = t.token(owner);
	const space = await ask(token, "POST", "spaces", { name: "../Play" });
	assert.equal(space.status, 200, JSON.stringify([space.json, t.errors]));
	assert.ok((await stat(join(t.home, "Pi Spaces", "-Play"))).isDirectory());
	const made = await ask(token, "POST", "sessions", { place: space.json.id, text: "Game night", requestId: "a" });
	await answered(token, made.json.id, 1);
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/archive`)).status, 200);
	assert.deepEqual((await ask(token, "GET", "home")).json.sessions, []);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "POST", "spaces", { name: "Mine" })).status, 403);
});

it("lists goals from documents with checkboxes, and checks a step off", async () => {
	const token = t.token(owner);
	const space = (await ask(token, "POST", "spaces", { name: "Planning" })).json.id;
	const markdown = "# Trip\n\n- [x] Pick dates\n- [ ] Book\n  - [ ] Book\n\n```\n- [ ] not a step\n```\n";
	const document = await as(owner, async (ctx) => {
		const make = withTicks(await ctx.get(Workspace, { workspace: space }), "make")!;
		return (await make.makeThing({ kind: DocumentKind.name, name: "Trip", input: { markdown } }, ctx)).thing;
	});
	const [row] = (await ask(token, "GET", "documents")).json.documents;
	assert.deepEqual(row, {
		id: document,
		workspace: space,
		session: null,
		name: "Trip",
		place: { id: space, name: "Planning" },
		done: 1,
		total: 3,
		next: { line: 3, text: "Book" },
	});
	const step = (body: unknown) => ask(token, "POST", `documents/${space}/${document}/step`, body);
	// Two steps say the same: the line decides which.
	assert.equal((await step({ line: 4, text: "Book", done: true })).status, 200);
	const read = await ask(token, "GET", `documents/${space}/${document}`);
	assert.equal(read.json.markdown, markdown.replace("  - [ ] Book", "  - [x] Book"));
	assert.equal(read.json.writable, true);
	assert.equal((await step({ line: 0, text: "Book", done: true })).status, 400);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `documents/${space}/${document}`)).status, 403);
});

it("renames, pins, moves, archives and restores a session, and renames a space", async () => {
	const token = t.token(owner);
	const space = (await ask(token, "POST", "spaces", { name: "Play" })).json.id;
	const { id } = (await ask(token, "POST", "sessions", { text: "Game night", requestId: "a" })).json;
	await answered(token, id, 1);
	const post = async (path: string, body: unknown) => {
		const { status, json } = await ask(token, "POST", path, body);
		assert.equal(status, 200, JSON.stringify([path, json, t.errors]));
	};
	const row = async () => (await ask(token, "GET", "home")).json.sessions.find((it: { id: string }) => it.id === id);
	await post(`sessions/${id}/name`, { name: " Friday games " });
	await post(`spaces/${space}/name`, { name: "Fun" });
	await post(`sessions/${id}/pin`, { pinned: true });
	await post(`sessions/${id}/move`, { place: space });
	const moved = await row();
	assert.deepEqual([moved.name, moved.pinned, moved.place], ["Friday games", true, { id: space, name: "Fun" }]);
	await post(`sessions/${id}/pin`, { pinned: false });
	await post(`sessions/${id}/move`, {});
	assert.deepEqual([(await row()).pinned, (await row()).place], [false, null]);
	await post(`sessions/${id}/archive`, {});
	const [gone] = (await ask(token, "GET", "archived")).json.sessions;
	assert.deepEqual([gone.id, gone.name], [id, "Friday games"]);
	await post(`sessions/${id}/restore`, { parent: gone.parent });
	assert.equal((await row()).name, "Friday games");
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	for (const [path, body] of [
		["name", { name: "Mine" }],
		["move", {}],
		["pin", { pinned: true }],
	] as const)
		assert.equal((await ask(stranger, "POST", `sessions/${id}/${path}`, body)).status, 403, path);
	assert.equal((await ask(stranger, "GET", `sessions/${id}/models`)).status, 403);
});

it("lists a session's models and changes its model", async () => {
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Think", requestId: "a" })).json;
	const { status, json } = await ask(token, "GET", `sessions/${id}/models`);
	assert.equal(status, 200, JSON.stringify([json, t.errors]));
	assert.equal(json.current.model, "faux-1");
	const [provider] = json.providers;
	assert.ok(provider.models.some((model: { id: string }) => model.id === "faux-thinking"));
	const choice = { provider: provider.id, model: "faux-thinking", thinking: "low" };
	assert.equal((await ask(token, "POST", `sessions/${id}/model`, choice)).status, 200);
	assert.deepEqual((await ask(token, "GET", `sessions/${id}/models`)).json.current, choice);
	assert.equal((await ask(token, "POST", `sessions/${id}/model`, { ...choice, model: "none" })).status, 403);
	assert.equal((await ask(token, "POST", `sessions/${id}/model`, { model: "x" })).status, 400);
});

it("starts a session on the model picked for it", async () => {
	const token = t.token(owner);
	const space = (await ask(token, "POST", "spaces", { name: "Play" })).json.id;
	const { status, json } = await ask(token, "GET", `models?place=${space}`);
	assert.equal(status, 200, JSON.stringify([json, t.errors]));
	assert.equal(json.current.model, "faux-1");
	assert.equal((await ask(token, "GET", "models")).json.current.model, "faux-1");
	const model = { provider: json.providers[0].id, model: "faux-thinking", thinking: "high" };
	const made = await ask(token, "POST", "sessions", { place: space, text: "Think", requestId: "a", model });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	assert.deepEqual((await ask(token, "GET", `sessions/${made.json.id}/models`)).json.current, model);
	await answered(token, made.json.id, 1);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `models?place=${space}`)).status, 403);
});

it("sends a picture with a message: the agent gets it, and the app can show it", async () => {
	const token = t.token(owner);
	const made = await ask(token, "POST", "sessions", { name: "This is off", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	const { id } = made.json;
	// A PNG of one pixel.
	const png = Buffer.from(
		"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
		"base64",
	);
	const slot = await ask(token, "POST", `sessions/${id}/files`, { name: "Screen shot.png" });
	assert.equal(slot.status, 200, JSON.stringify([slot.json, t.errors]));
	const bearer = { authorization: `Bearer ${token}` };
	const put = await fetch(new URL(slot.json.url, base()), { method: "PUT", headers: bearer, body: png });
	assert.equal(put.status, 200, await put.text());
	const message = { text: "This is off", files: [slot.json.file], requestId: "b" };
	const sent = await ask(token, "POST", `sessions/${id}/messages`, message);
	assert.equal(sent.status, 200, JSON.stringify([sent.json, t.errors]));
	const [input] = (await answered(token, id, 1)).items;
	assert.equal(input.text, "This is off");
	assert.deepEqual(input.files, [{ name: "Screen shot.png", machine: slot.json.file.machine, path: slot.json.file.path, opened: true }]);
	const path = `${id}/${input.files[0].machine}${input.files[0].path.split("/").map(encodeURIComponent).join("/")}`;
	const shown = await fetch(`${base()}/x/pi.files/download/${path}`, { headers: bearer });
	assert.deepEqual([shown.status, Buffer.from(await shown.arrayBuffer()).equals(png)], [200, true]);
	assert.equal((await ask(token, "GET", "home")).json.sessions[0].name, "This is off");
	const only = await ask(token, "POST", `sessions/${id}/messages`, { ...message, text: "", requestId: "c" });
	assert.equal(only.status, 200, JSON.stringify(only.json));
	const { items } = await answered(token, id, 2);
	assert.deepEqual([items.at(-2).text, items.at(-2).files.length], ["", 1]);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "POST", `sessions/${id}/files`, { name: "x.png" })).status, 403);
});

it("shows a question, takes its answer, and lists what works", async () => {
	const ask1 = 'return await tools.pi__things__workspace__ask({ question: "Which wood?", choices: ["Larch", "Oak"], why: "For the beds" });';
	await script([callAnswer("codemode", { code: ask1 }), "I asked you.", "Larch it is."]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Beds", requestId: "a" })).json;
	await answered(token, id, 1);
	const { questions, sessions } = (await ask(token, "GET", "home")).json;
	assert.equal(questions.length, 1, JSON.stringify(t.errors));
	const { id: question, at: _at, place: _place, ...rest } = questions[0];
	const expected = { session: id, question: "Which wood?", why: "For the beds", choices: ["Larch", "Oak"], answerable: true };
	assert.deepEqual(rest, expected);
	assert.equal(sessions[0].state, "needs-you");
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "POST", `questions/${question}/answer`, { text: "Oak" })).status, 403);
	assert.equal((await ask(token, "POST", `questions/${question}/answer`, { text: "Pine" })).status, 400);
	assert.equal((await ask(token, "POST", `questions/${question}/answer`, { text: "Larch" })).status, 200);
	const { items } = await answered(token, id, 2);
	assert.equal(items.at(-1).text, "Larch it is.");
	assert.deepEqual((await ask(token, "GET", "home")).json.questions, []);
	// Answered already.
	assert.equal((await ask(token, "POST", `questions/${question}/answer`, { text: "Oak" })).status, 400);
});

it("shows and answers an Ask plugin question from Global, like Pi's own", async () => {
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Beds", requestId: "a" })).json;
	const raised = await agentAsks(
		t.host,
		id as SessionId,
		AskRequest,
		{
			input: {
				handoff: false,
				allowOther: true,
				prompts: [{ title: "Which wood?", body: "For the beds", multiple: false, choices: [{ label: "Larch" }, { label: "Oak" }] }],
			},
			why: "",
		},
		context,
	);
	const home = (await ask(token, "GET", "home")).json;
	const shown = home.questions.find((it: { id: string }) => it.id === raised);
	const { id: _id, at: _at, place, ...rest } = shown;
	assert.deepEqual(rest, {
		session: id,
		question: "Which wood?",
		why: "For the beds",
		choices: ["Larch", "Oak"],
		answerable: true,
	});
	assert.match(place, /Root/);
	assert.equal(home.sessions.find((it: { id: string }) => it.id === id).state, "needs-you");
	// The answer of the app is words: the plugin makes it the label the Ask plugin expects.
	assert.equal((await ask(token, "POST", `questions/${raised}/answer`, { text: "Oak" })).status, 200);
	const view = await as(owner, async (ctx) => (await ctx.get(Request, { request: raised as RequestId })).read({}, ctx));
	assert.equal(view?.outcome?.kind, "resolved");
	assert.deepEqual((view?.outcome as { result?: unknown } | null)?.result, { responses: [{ selections: ["Oak"] }] });
	assert.equal((await ask(token, "GET", "home")).json.questions.some((it: { id: string }) => it.id === raised), false);

	// A prompt with no choices is answered in words (the Ask plugin's `other`).
	const textOnly = await agentAsks(
		t.host,
		id as SessionId,
		AskRequest,
		{
			input: {
				handoff: false,
				allowOther: true,
				prompts: [{ title: "Does the card open?", body: "Tell me what you see.", multiple: false, choices: [] }],
			},
			why: "",
		},
		context,
	);
	const open = (await ask(token, "GET", "home")).json.questions.find((it: { id: string }) => it.id === textOnly);
	assert.deepEqual([open.question, open.why, open.choices, open.answerable], ["Does the card open?", "Tell me what you see.", null, true]);
	assert.equal((await ask(token, "POST", `questions/${textOnly}/answer`, { text: "Yes, it opens." })).status, 200);
	const answered = await as(owner, async (ctx) => (await ctx.get(Request, { request: textOnly as RequestId })).read({}, ctx));
	assert.deepEqual((answered?.outcome as { result?: unknown } | null)?.result, {
		responses: [{ selections: [], other: "Yes, it opens." }],
	});

	// Several choices at once, or several prompts, are answered in Pi Roam's own form: the app's card holds one answer.
	const multi = await agentAsks(
		t.host,
		id as SessionId,
		AskRequest,
		{
			input: {
				handoff: false,
				allowOther: true,
				prompts: [{ title: "Which ones?", multiple: true, choices: [{ label: "A" }, { label: "B" }] }],
			},
			why: "",
		},
		context,
	);
	const two = await agentAsks(
		t.host,
		id as SessionId,
		AskRequest,
		{
			input: {
				handoff: false,
				allowOther: true,
				prompts: [
					{ title: "One?", multiple: false, choices: [{ label: "Yes" }] },
					{ title: "Two?", multiple: false, choices: [{ label: "No" }] },
				],
			},
			why: "",
		},
		context,
	);
	const waitingNow = (await ask(token, "GET", "home")).json.questions;
	for (const [request, question] of [
		[multi, "Which ones?"],
		[two, "One?\nTwo?"],
	] as const) {
		const row = waitingNow.find((it: { id: string }) => it.id === request);
		assert.deepEqual([row.question, row.answerable], [question, false], JSON.stringify(row));
	}
});

it("lists a session's subagents, and reads and writes to one", async () => {
	const spawn = 'return await tools.pi__subagents__tools__spawn({ name: "scout", task: "Look around", wait: true });';
	await script([callAnswer("codemode", { code: spawn }), "Seen it all.", "The scout is back.", "Once more."]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Scout", requestId: "a" })).json;
	await answered(token, id, 1);
	const { agents } = (await ask(token, "GET", `sessions/${id}/agents`)).json;
	assert.deepEqual([agents.length, agents[0].name, agents[0].state], [1, "scout", "idle"]);
	const scout = async () => (await ask(token, "GET", `sessions/${id}?agent=${agents[0].id}`)).json.items;
	assert.equal((await scout()).at(-1).text, "Seen it all.");
	const message = { text: "Again", requestId: "b", agent: agents[0].id, after: true };
	assert.equal((await ask(token, "POST", `sessions/${id}/messages`, message)).status, 200);
	for (let tries = 0; tries < 50 && (await scout()).length < 4; tries++)
		await new Promise((resolve) => setTimeout(resolve, 100));
	assert.deepEqual((await scout()).slice(-2).map((item: { kind: string }) => item.kind), ["input", "answer"]);
});

it("stops a session with all its subagents, and it stays stopped", async () => {
	const spawn = 'for (const name of ["a", "b"]) await tools.pi__subagents__tools__spawn({ name, task: "Wait" });';
	await script([callAnswer("codemode", { code: spawn }), callAnswer("bash", { command: "sleep 60" })]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Swarm", requestId: "a" })).json;
	const row = async () => (await ask(token, "GET", "home")).json.sessions[0];
	for (let tries = 0; tries < 100 && (await row()).work?.agents !== 2; tries++)
		await new Promise((resolve) => setTimeout(resolve, 100));
	assert.equal((await row()).work?.agents, 2);
	assert.equal((await ask(token, "POST", `sessions/${id}/stop`, {})).status, 200);
	await new Promise((resolve) => setTimeout(resolve, 2000));
	const { agents } = (await ask(token, "GET", `sessions/${id}/agents`)).json;
	assert.deepEqual(agents.map((it: { state: string }) => it.state), ["stopped", "stopped"]);
	assert.notEqual((await row()).state, "working");
});

it("makes a chief that starts a session in a space and hands it work", async () => {
	// Its script finds the space by name: it is made after the chief, which keeps the model it was made with.
	const code =
		"const spaces = await tools.pi__things__workspace__workspaces({});" +
		'const { workspace } = spaces.find((it) => it.name === "Kitchen");' +
		'const { session } = await tools.pi__sessions__session__make({ workspace, name: "Menu", shared: true });' +
		'return await tools.pi__agent_to_agent__messages__send({ session, message: "Plan the menu" });';
	await script([callAnswer("codemode", { code }), "Done."]);
	const token = t.token(owner);
	const space = (await ask(token, "POST", "spaces", { name: "Garden" })).json.id;
	assert.equal((await ask(token, "GET", "home")).json.chief, null);
	const made = await ask(token, "POST", "chief", { spaces: [space] });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	assert.deepEqual((await ask(token, "POST", "chief", { spaces: [space] })).json, made.json);
	assert.equal((await ask(token, "GET", "home")).json.chief, made.json.id);
	// A space made later is the chief's too.
	const later = (await ask(token, "POST", "spaces", { name: "Kitchen" })).json.id;
	await script(["The menu is planned."]);
	await ask(token, "POST", `sessions/${made.json.id}/messages`, { text: "Plan dinner", requestId: "a" });
	await answered(token, made.json.id, 1);
	const { sessions } = (await ask(token, "GET", "home")).json;
	const menu = sessions.find((it: { name: string }) => it.name === "Menu");
	assert.deepEqual(menu?.place, { id: later, name: "Kitchen" }, JSON.stringify(sessions));
	const { items } = await answered(token, menu.id, 1);
	assert.deepEqual([items[0].author, items[0].mine, items[0].text], ["Chief", false, "Plan the menu"]);
	await ask(token, "POST", `sessions/${made.json.id}/archive`);
	assert.equal((await ask(token, "GET", "home")).json.chief, null);
});

it("says what each step did, and shows one whole", async () => {
	await writeFile(join(t.home, "beds.txt"), "one\ntwo\n");
	const edit = { path: join(t.home, "beds.txt"), edits: [{ oldText: "two", newText: "three" }] };
	await script([
		callAnswer("bash", { command: "printf 'larch\\noak'" }),
		callAnswer("edit", edit),
		callAnswer("bash", { command: "exit 3" }),
		"Done.",
	]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Work", requestId: "a" })).json;
	const { items } = await answered(token, id, 1);
	const { steps } = items.find((it: { kind: string }) => it.kind === "steps");
	const said = steps.map((it: Record<string, unknown>) => [it.kind, it.verb, it.object, it.state, it.added, it.removed]);
	assert.deepEqual(said, [
		["command", "Ran", "printf 'larch\\noak'", "done", undefined, undefined],
		["edit", "Edited", "beds.txt", "done", 1, 1],
		["command", "Ran", "exit 3", "failed", undefined, undefined],
	]);
	const whole = async (step: { id: string; entry: number }) =>
		(await ask(token, "GET", `sessions/${id}/steps/${step.entry}?call=${encodeURIComponent(step.id)}`)).json;
	assert.match((await whole(steps[0])).output, /larch\noak/);
	assert.match((await whole(steps[1])).diff, /three/);
	assert.equal((await whole(steps[2])).failed, true);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `sessions/${id}/steps/${steps[0].entry}?call=${steps[0].id}`)).status, 403);
});

it("lists machines, starts a session on one, and moves it", async () => {
	const token = t.token(owner);
	const { json } = await ask(token, "GET", "machines");
	assert.deepEqual([json.machines.length, json.machines[0].usable, json.adds], [1, true, ["ssh"]], JSON.stringify([json, t.errors]));
	const machine = json.machines[0].id;
	const location = { kind: "scratch", machine };
	const made = await ask(token, "POST", "sessions", { text: "Hi", requestId: "a", location });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	await answered(token, made.json.id, 1);
	const where = async () => (await ask(token, "GET", `sessions/${made.json.id}/location`)).json.location;
	assert.equal((await where()).machine, machine);
	const moved = await ask(token, "POST", `sessions/${made.json.id}/location`, { machine, folder: t.home });
	assert.equal(moved.status, 200, JSON.stringify([moved.json, t.errors]));
	assert.match((await where()).folder, new RegExp(`${basename(t.home)}$`));
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/location`, { machine, folder: "/no/such/folder" })).status, 400);
});

it("adds a server, only for who may, and never one it can't reach", async () => {
	const token = t.token(owner);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	const address = { host: "127.0.0.1", port: 9, user: "ann" };
	assert.equal((await ask(token, "POST", "machines/scan", address)).status, 400);
	assert.equal((await ask(token, "POST", "machines/scan", { host: "-oProxyCommand=x" })).status, 400);
	assert.equal((await ask(stranger, "POST", "machines/scan", address)).status, 403);
	const key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ4bZt2nPnYz8xYk0l5b0m0q1c2d3e4f5g6h7i8j9k0l";
	const added = await ask(token, "POST", "machines", { name: "Cloud", ...address, keys: [key] });
	assert.equal(added.status, 200, JSON.stringify([added.json, t.errors]));
	const names = (await ask(token, "GET", "machines")).json.machines.map((it: { name: string }) => it.name);
	assert.ok(names.includes("Cloud"), JSON.stringify(names));
	assert.equal((await ask(stranger, "POST", "machines", { name: "Mine", ...address, keys: [key] })).status, 403);
});

it("refuses a malformed body", async () => {
	const token = t.token(owner);
	assert.equal((await ask(token, "POST", "sessions", { text: "  ", requestId: "a" })).status, 400);
	assert.equal((await ask(token, "POST", "sessions", [])).status, 400);
});

// The routes end to end: a real Pi Roam server with this plugin and a faux model, driven over HTTP as the app does.

import assert from "node:assert/strict";
import { createDecipheriv, createECDH, createHmac, createPublicKey, randomBytes, verify } from "node:crypto";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { cp, mkdir, mkdtemp, readdir, rm, stat, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { afterEach, beforeEach, it } from "node:test";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";
import {
	AllPeople,
	BACKGROUND_CONTEXT as context,
	type Ctx,
	type PiRoamPrincipal,
	Question,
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

import { SignIns } from "@earendil-works/pi-roam/v1/server/sign-in";
import { Alerts, isPushService, standingAtPi } from "../alerts.ts";
import { type Goal, Pim } from "../contract.ts";
import { makeKeys, seal, vapid } from "../push-crypto.ts";
import { makeSpace, markRead } from "../sessions.ts";
import { linesOf } from "../steps-of.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));

let t: TestServer;
let owner: PagePerson;
let plugin: string;

beforeEach(async () => {
	// A folder of its own: a test server refuses a plugin with Pi Roam's own plugins below it (`node_modules`).
	plugin = await mkdtemp(join(tmpdir(), "ios-plugin-"));
	for (const name of await readdir(ROOT))
		if ((/\.(tsx?|json|md|png)$/.test(name) && name !== "package-lock.json") || name === "web")
			await cp(join(ROOT, name), join(plugin, name), { recursive: true });
	t = await testServer({ plugins: [plugin, TEST_MODEL_PROVIDER] }, context);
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

/** The rows the plugin's own store holds in `table` (`store:table`), read as SQLite keeps them. */
function stored(store: string, table: string): Record<string, unknown>[] {
	const db = new DatabaseSync(join(t.dataDir, "server", "store.sqlite"), { readOnly: true });
	try {
		db.exec("PRAGMA busy_timeout = 1000");
		return db.prepare(`SELECT * FROM "${store}:${table}"`).all() as Record<string, unknown>[];
	} finally {
		db.close();
	}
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
	assert.equal(first.items[0].authorKind, "person");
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
	// A mark in the future is kept to now: the next answer still counts as new.
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/read`, { at: Date.now() + 86_400_000 })).status, 200);
	await script(["After the future mark."]);
	await ask(token, "POST", `sessions/${made.json.id}/messages`, { text: "One more", requestId: "c" });
	await answered(token, made.json.id, 3);
	assert.equal((await row()).unread, true);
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

it("makes a space with a folder of its own, and archives a session", async () => {
	const token = t.token(owner);
	const spaces = join(t.home, "Pi Spaces");
	const space = await ask(token, "POST", "spaces", { name: "../Play" });
	assert.equal(space.status, 200, JSON.stringify([space.json, t.errors]));
	const first = await readdir(spaces);
	assert.equal(first.length, 1, JSON.stringify(first));
	assert.match(first[0]!, /^space-[0-9a-f-]{36}$/);
	assert.ok((await stat(join(spaces, first[0]!))).isDirectory());
	// Names that would collide (and the same name again) get folders of their own.
	for (const name of ["../Play", "a/b", "a-b"]) {
		assert.equal((await ask(token, "POST", "spaces", { name })).status, 200, JSON.stringify(t.errors));
	}
	const all = await readdir(spaces);
	assert.equal(all.length, 4, JSON.stringify(all));
	for (const name of all) assert.ok((await stat(join(spaces, name))).isDirectory());
	const made = await ask(token, "POST", "sessions", { place: space.json.id, text: "Game night", requestId: "a" });
	await answered(token, made.json.id, 1);
	assert.equal((await ask(token, "POST", `sessions/${made.json.id}/archive`)).status, 200);
	assert.deepEqual((await ask(token, "GET", "home")).json.sessions, []);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "POST", "spaces", { name: "Mine" })).status, 403);
	assert.equal((await readdir(spaces)).length, 4, "a refused make leaves no folder behind");
	// The spaces folder itself must be a real folder: a file or a link is refused, nothing written through it.
	await rm(spaces, { recursive: true, force: true });
	await writeFile(spaces, "not a folder");
	assert.equal((await ask(token, "POST", "spaces", { name: "File" })).status, 400);
	await rm(spaces, { force: true });
	const outside = join(t.home, "Outside");
	await mkdir(outside, { recursive: true });
	await symlink(outside, spaces);
	assert.equal((await ask(token, "POST", "spaces", { name: "Link" })).status, 400);
	assert.deepEqual(await readdir(outside), [], "a link is not written through");
});

it("leaves no made folder behind when a space is refused", async () => {
	const spaces = join(t.home, "Pi Spaces");
	// A name the project kind refuses: the folder the app made for it is removed again.
	await assert.rejects(as(owner, (ctx) => makeSpace("x".repeat(201), t.home, ctx)));
	assert.deepEqual(await readdir(spaces), [], "a refused make leaves no folder behind");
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

it("lists a session's things: documents with previews, questions waiting or answered, and renames a document", async () => {
	const ask1 = 'return await tools.pi__things__workspace__ask({ question: "Which wood?", choices: ["Larch", "Oak"], why: "For the beds" });';
	await script([callAnswer("codemode", { code: ask1 }), "I asked you.", "Larch it is."]);
	const token = t.token(owner);
	const made = await ask(token, "POST", "sessions", { text: "Beds", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	const id = made.json.id as string;
	await answered(token, id, 1);
	const made_ = await as(owner, async (ctx) => {
		const make = withTicks(await ctx.get(Workspace, { workspace: id as WorkspaceId }), "make")!;
		const one = await make.makeThing(
			{ kind: DocumentKind.name, name: "Beds", input: { markdown: "# Beds\n\nThree beds along the wall.\n\n- [x] Measure\n- [ ] Order timber\n" } },
			ctx,
		);
		const two = await make.makeThing({ kind: DocumentKind.name, name: "Note", input: { markdown: "Garlic by the wall.\nBeans on the fence." } }, ctx);
		return [one.thing, two.thing];
	});
	const [beds, note] = made_;
	const things = async (who = token) => {
		const { status, json } = await ask(who, "GET", `sessions/${id}/things`);
		assert.equal(status, 200, JSON.stringify([json, t.errors]));
		return json;
	};
	const first = await things();
	assert.equal(first.session, id);
	assert.deepEqual(first.documents, [
		{
			id: beds,
			workspace: id,
			session: id,
			name: "Beds",
			place: null,
			done: 1,
			total: 2,
			next: { line: 5, text: "Order timber" },
			preview: "Three beds along the wall.",
		},
		{ id: note, workspace: id, session: id, name: "Note", place: null, done: 0, total: 0, next: null, preview: "Garlic by the wall. Beans on the fence." },
	]);
	assert.deepEqual(first.widgets, []);
	const waiting = first.questions[0];
	assert.equal(waiting.session, id);
	assert.equal(typeof waiting.place, "string");
	assert.equal(waiting.question, "Which wood?");
	assert.equal(waiting.why, "For the beds");
	assert.deepEqual(waiting.choices, ["Larch", "Oak"]);
	assert.equal(waiting.answerable, true);
	assert.equal(waiting.status, "open");
	assert.equal((await ask(token, "POST", `questions/${waiting.id}/answer`, { text: "Larch" })).status, 200);
	await answered(token, id, 2);
	const after = await things();
	assert.equal(after.questions.length, 1);
	assert.equal(after.questions[0].id, waiting.id);
	assert.equal(after.questions[0].status, "answered");
	assert.equal(after.questions[0].answer, "Larch");
	assert.equal(after.questions[0].answerable, false);
	// A request raised at the session's place, not in a transcript (the way a bot asks): it is the session's too.
	await as(owner, async (ctx) => {
		const ref = await ctx.get(Workspace, { workspace: id as WorkspaceId });
		await withTicks(ref, "request")!.raise(
			{ type: Question.name, input: { question: "Which hotel?", choices: ["Grand", "Pension"] }, why: "Trip" },
			ctx,
		);
	});
	const asked = await things();
	assert.deepEqual(
		asked.questions.map((it: { question: string; status: string }) => [it.question, it.status]),
		[
			["Which hotel?", "open"],
			["Which wood?", "answered"],
		],
	);
	const renamed = await ask(token, "POST", `documents/${id}/${beds}/name`, { name: "Garden beds" });
	assert.equal(renamed.status, 200, JSON.stringify([renamed.json, t.errors]));
	assert.deepEqual(
		(await things()).documents.map((it: { name: string }) => it.name),
		["Garden beds", "Note"],
	);
	assert.equal((await ask(token, "POST", `documents/${id}/${beds}/name`, { name: " " })).status, 400);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `sessions/${id}/things`)).status, 403);
	assert.equal((await ask(stranger, "POST", `documents/${id}/${beds}/name`, { name: "Mine" })).status, 403);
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


it("serves a tool result's picture through the checked route, and refuses strangers and hidden expansion parts", async () => {
	const token = t.token(owner);
	// A 1x1 transparent PNG emitted by a code mode script (the picture a tool result shows).
	const png = Buffer.from(
		"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=",
		"base64",
	);
	const code = `image({ type: "image", data: ${JSON.stringify(png.toString("base64"))}, mimeType: "image/png" });`;
	await script([callAnswer("codemode", { code }), "Done."]);
	const made = await ask(token, "POST", "sessions", { text: "Show a picture", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const { id } = made.json;
	const { items } = await answered(token, id, 1);
	const stepsItem = items.find((item: { kind: string }) => item.kind === "steps");
	assert.ok(stepsItem);
	const step = stepsItem.steps[0];
	assert.equal(step.imageCount, 1);
	const detail = (
		await ask(token, "GET", `sessions/${id}/steps/${step.entry}?call=${encodeURIComponent(step.id)}`)
	).json;
	assert.equal(detail.images.length, 1);
	const [image] = detail.images;
	assert.equal(image.mime, "image/png");
	assert.equal(image.source.kind, "entry");
	const path = `sessions/${id}/images/${image.source.entry}/${image.id}`;
	const bearer = { authorization: `Bearer ${token}` };
	const shown = await fetch(`${base()}/x/khosla.ios/${path}`, { headers: bearer });
	assert.equal(shown.status, 200);
	assert.equal(shown.headers.get("content-type"), "image/png");
	assert.equal(Buffer.from(await shown.arrayBuffer()).equals(png), true);
	// A wrong id for the same entry is refused; so is a hidden mention expansion's part.
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await fetch(`${base()}/x/khosla.ios/${path}`, { headers: { authorization: `Bearer ${stranger}` } })).status, 403);
	assert.equal((await fetch(`${base()}/x/khosla.ios/sessions/${id}/images/${image.source.entry}/e-0-0-0`, { headers: bearer })).status, 400);
	// The message with a file attachment keeps its attachment as a file, not as an exposed hidden image block.
	const slot = await ask(token, "POST", `sessions/${id}/files`, { name: "Shot.png" });
	const put = await fetch(new URL(slot.json.url, base()), { method: "PUT", headers: bearer, body: png });
	assert.equal(put.status, 200, await put.text());
	await ask(token, "POST", `sessions/${id}/messages`, {
		text: "Here", files: [slot.json.file], requestId: "b", after: true,
	});
	const after = await answered(token, id, 2);
	const withFile = after.items.find((item: { files?: unknown[] }) => (item.files?.length ?? 0) === 1);
	assert.equal(withFile.kind, "input");
	assert.equal(withFile.images, undefined);
});

it("refuses a Viewer's upload, and marks only the reader's own messages", async () => {
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { name: "Shared notes", requestId: "a" })).json;
	const editor = await person(t, { name: "Ann", in: [id as WorkspaceId], role: "editor" }, context);
	const viewer = await person(t, { name: "Viewer", in: [id as WorkspaceId], role: "viewer" }, context);
	const editorToken = t.token(editor);
	assert.equal((await ask(editorToken, "POST", `sessions/${id}/messages`, { text: "From Ann", requestId: "b" })).status, 200);
	await answered(editorToken, id, 1);
	// The owner reads another person's message as theirs, not as mine.
	const mine = async (who: string) => {
		const { status, json } = await ask(who, "GET", `sessions/${id}`);
		assert.equal(status, 200, JSON.stringify(json));
		return json.items.find((item: { text?: string }) => item.text === "From Ann");
	};
	assert.deepEqual([(await mine(token)).author, (await mine(token)).mine], ["Ann", false]);
	assert.deepEqual([(await mine(editorToken)).author, (await mine(editorToken)).mine], ["Ann", true]);
	// A Viewer may read the session, not write a file into it.
	const viewerToken = t.token(viewer);
	assert.equal((await ask(viewerToken, "GET", `sessions/${id}`)).status, 200);
	assert.equal((await ask(viewerToken, "POST", `sessions/${id}/files`, { name: "x.png" })).status, 403);
	assert.equal((await ask(token, "POST", `sessions/${id}/files`, { name: "x.png" })).status, 200);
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

it("lists a session's subagents, and reads and writes to one", async () => {
	const spawn = 'return await tools.pi__subagents__tools__spawn({ name: "scout", task: "Look around", wait: true });';
	await script([callAnswer("codemode", { code: spawn }), "Seen it all.", "The scout is back.", "Once more."]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Scout", requestId: "a" })).json;
	await answered(token, id, 1);
	const { agents } = (await ask(token, "GET", `sessions/${id}/agents`)).json;
	assert.deepEqual([agents.length, agents[0].name, agents[0].state], [1, "scout", "idle"]);
	// The Threads sheet's route: the main conversation's model, the thread's own model and fork, and the same archive flag.
	const listedThreads = (await ask(token, "GET", `sessions/${id}/threads`)).json;
	assert.equal(typeof listedThreads.main, "string");
	assert.deepEqual(Object.keys(listedThreads.mainModel).sort(), ["model", "provider", "thinking"]);
	assert.deepEqual([listedThreads.archived, listedThreads.canArchive], [[], true]);
	assert.equal(listedThreads.threads.length, 1);
	const [thread] = listedThreads.threads;
	assert.deepEqual(
		[thread.id, thread.conversation, thread.name, thread.state, thread.forked, thread.failedReason],
		[agents[0].id, agents[0].id, "scout", "idle", false, undefined],
	);
	assert.deepEqual(Object.keys(thread.model).sort(), ["model", "provider", "thinking"]);
	const scout = async () => (await ask(token, "GET", `sessions/${id}?agent=${agents[0].id}`)).json.items;
	assert.equal((await scout()).at(-1).text, "Seen it all.");
	const message = { text: "Again", requestId: "b", agent: agents[0].id, after: true };
	assert.equal((await ask(token, "POST", `sessions/${id}/messages`, message)).status, 200);
	for (let tries = 0; tries < 50 && (await scout()).length < 4; tries++)
		await new Promise((resolve) => setTimeout(resolve, 100));
	assert.deepEqual((await scout()).slice(-2).map((item: { kind: string }) => item.kind), ["input", "answer"]);
});

it("archives subagents one at a time or all finished ones, restores them, and tells the role that may", async () => {
	const spawn = 'for (const name of ["a", "b"]) await tools.pi__subagents__tools__spawn({ name, task: "Look at " + name, wait: true });';
	await script([callAnswer("codemode", { code: spawn }), "A is done.", "B is done.", "Both are done."]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Archive", requestId: "a" })).json;
	await answered(token, id, 1);
	// Both subagents answered and rest (done) by the time the main conversation answered.
	const listed = async (who = token) => (await ask(who, "GET", `sessions/${id}/agents`)).json;
	for (let tries = 0; tries < 100; tries++) {
		const now = await listed();
		if (now.agents.length === 2 && now.agents.every((it: { state: string }) => it.state === "idle")) break;
		await new Promise((resolve) => setTimeout(resolve, 100));
	}
	const before = await listed();
	assert.equal(before.canArchive, true);
	assert.deepEqual(before.archived, []);
	assert.deepEqual(before.agents.map((it: { name: string }) => it.name).sort(), ["a", "b"]);
	const [first] = before.agents as { id: string; name: string }[];

	// Archive one: it leaves the active list and shows among the archived, with its state kept.
	assert.deepEqual(await ask(token, "POST", `sessions/${id}/agents/${first.id}/archive`, { archived: true }), { status: 200, json: {} });
	const one = await listed();
	assert.deepEqual([one.agents.length, one.archived.length, one.archived[0].id], [1, 1, first.id]);
	assert.equal(one.archived[0].state, "idle");
	// The threads route carries the archived thread too, with its fork and model.
	const archivedThread = (await ask(token, "GET", `sessions/${id}/threads`)).json.archived[0];
	assert.deepEqual([archivedThread.conversation, archivedThread.name, archivedThread.forked], [first.id, first.name, false]);
	// Restore brings it back.
	assert.equal((await ask(token, "POST", `sessions/${id}/agents/${first.id}/archive`, { archived: false })).status, 200);
	const restored = await listed();
	assert.deepEqual([restored.agents.length, restored.archived.length], [2, 0]);

	// Refusals: a missing flag, a conversation id that is not one, a subagent that does not exist.
	assert.equal((await ask(token, "POST", `sessions/${id}/agents/${first.id}/archive`, {})).status, 400);
	assert.equal((await ask(token, "POST", `sessions/${id}/agents/not-a-key/archive`, { archived: true })).status, 400);
	assert.equal((await ask(token, "POST", `sessions/${id}/agents/999999/archive`, { archived: true })).status, 400);

	// Archive all takes every finished one.
	const all = await ask(token, "POST", `sessions/${id}/agents/archive-all`, {});
	assert.deepEqual([all.status, all.json.archived], [200, 2]);
	const gone = await listed();
	assert.deepEqual([gone.agents.length, gone.archived.length], [0, 2]);
	// Restoring one puts it back among the active ones while the other stays archived.
	assert.equal((await ask(token, "POST", `sessions/${id}/agents/${first.id}/archive`, { archived: false })).status, 200);
	assert.deepEqual([(await listed()).agents.length, (await listed()).archived.length], [1, 1]);

	// A viewer reads the list but may not archive; a stranger may not even read it.
	const viewer = t.token(await person(t, { name: "Watcher", in: [id as WorkspaceId], role: "viewer" }, context));
	const seen = await listed(viewer);
	assert.deepEqual([seen.canArchive, seen.agents.length, seen.archived.length], [false, 1, 1]);
	const seenThreads = (await ask(viewer, "GET", `sessions/${id}/threads`)).json;
	assert.deepEqual([seenThreads.canArchive, seenThreads.threads.length, seenThreads.archived.length], [false, 1, 1]);
	assert.equal((await ask(viewer, "POST", `sessions/${id}/agents/${first.id}/archive`, { archived: true })).status, 403);
	assert.equal((await ask(viewer, "POST", `sessions/${id}/agents/archive-all`, {})).status, 403);
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `sessions/${id}/agents`)).status, 403);
	assert.equal((await ask(stranger, "GET", `sessions/${id}/threads`)).status, 403);
	assert.equal((await ask(stranger, "POST", `sessions/${id}/agents/${first.id}/archive`, { archived: true })).status, 403);
	assert.equal((await ask(stranger, "POST", `sessions/${id}/agents/archive-all`, {})).status, 403);
});

it("brings a subagent's answer to the main conversation as its report, with who sent it", async () => {
	// Without `wait`, its answer comes to the main conversation as a message by the subagent.
	const spawn = 'return await tools.pi__subagents__tools__spawn({ name: "scout", task: "Look around" });';
	await script([callAnswer("codemode", { code: spawn }), "Done."]);
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Scout", requestId: "a" })).json;
	let report: Record<string, unknown> | undefined;
	// 30s: a subagent's report can take a while on a loaded machine.
	for (let tries = 0; tries < 300 && report === undefined; tries++) {
		const { items } = (await ask(token, "GET", `sessions/${id}`)).json;
		report = items.find((item: { authorKind?: string }) => item.authorKind === "subagent");
		if (report === undefined) await new Promise((resolve) => setTimeout(resolve, 100));
	}
	assert.ok(report !== undefined, "no subagent report arrived");
	assert.deepEqual(
		[report.author, report.outcome, report.mine, report.text],
		["scout", "answered", false, "Done."],
	);
	// The conversation it names is the subagent's own, and its first word there is the main agent's message to it.
	assert.match(String(report.conversation), /^[1-9][0-9]*$/);
	const inside = (await ask(token, "GET", `sessions/${id}?agent=${report.conversation}`)).json;
	const first = inside.items[0];
	assert.deepEqual([first.authorKind, first.mine, first.text], ["conversation", false, "Look around"]);
	assert.match(String(first.conversation), /^[1-9][0-9]*$/);
	assert.notEqual(first.conversation, report.conversation);
	assert.equal(inside.items.at(-1).text, "Done.");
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
	assert.deepEqual(
		[items[0].author, items[0].authorKind, items[0].mine, items[0].text],
		["Chief", "agent", false, "Plan the menu"],
	);
	assert.equal(items[0].session, made.json.id);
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
	const broken = await fetch(`${base()}/x/khosla.ios/sessions`, {
		method: "POST",
		headers: { "content-type": "application/json", authorization: `Bearer ${token}` },
		body: "{not json",
	});
	assert.equal(broken.status, 400);
});

it("answers Pim's page as the person: goals, spaces, the chief, and what is done with a session", async () => {
	const token = t.token(owner);
	const { id } = (await ask(token, "POST", "sessions", { text: "Hi", requestId: "a" })).json;
	await answered(token, id, 1);
	const pim = <T>(call: (pim: Awaited<ReturnType<typeof held>>, ctx: Ctx<PiRoamPrincipal>) => Promise<T>) =>
		as(owner, async (ctx) => call(await held(ctx), ctx));
	const session = id as Goal["session"] & string;
	await as(owner, async (ctx) => {
		const make = withTicks(await ctx.get(Workspace, { workspace: id as WorkspaceId }), "make")!;
		const markdown = "# Beds\n\n- [x] Measure\n- [ ] Order timber\n";
		await make.makeThing({ kind: DocumentKind.name, name: "Beds", input: { markdown } }, ctx);
	});
	const [goal] = await pim((it, ctx) => it.goals(ctx));
	assert.deepEqual([goal!.name, goal!.done, goal!.total, goal!.next?.text], ["Beds", 1, 2, "Order timber"]);
	await pim((it, ctx) => it.step({ workspace: goal!.workspace, document: goal!.id, ...goal!.next!, done: true }, ctx));
	assert.equal((await pim((it, ctx) => it.goals(ctx)))[0]!.next, null);

	const space = await pim((it, ctx) => it.makeSpace({ name: "Boat" }, ctx));
	await pim((it, ctx) => it.move({ session, to: space }, ctx));
	await pim((it, ctx) => it.pin({ session, pinned: true }, ctx));
	const { sessions } = (await ask(token, "GET", "home")).json;
	assert.deepEqual([sessions[0].place.name, sessions[0].pinned], ["Boat", true]);
	assert.equal(await pim((it, ctx) => it.chief(ctx)), null);
	const chief = await pim((it, ctx) => it.setChief({ spaces: [space] }, ctx));
	assert.equal(await pim((it, ctx) => it.chief(ctx)), chief);
	await pim((it, ctx) => it.archive({ session }, ctx));
	const [gone] = await pim((it, ctx) => it.archived(ctx));
	assert.equal(gone!.id, id);
	await pim((it, ctx) => it.restore({ session, parent: gone!.parent }, ctx));
	assert.equal((await pim((it, ctx) => it.archived(ctx))).length, 0);

	const stranger = await person(t, { name: "Stranger" }, context);
	await as(stranger, async (ctx) => {
		const it = await held(ctx);
		await assert.rejects(async () => it.goals(ctx));
		await assert.rejects(async () => it.archive({ session }, ctx));
		await assert.rejects(async () => it.stop({ session }, ctx));
	});
});

const held = (ctx: Ctx<PiRoamPrincipal>) => ctx.get(Pim, {});

it("serves the home screen page and its worker to anyone, and a sign-in link only to the person signed in", async () => {
	const get = (path: string) => fetch(`${base()}/x/khosla.ios/${path}`);
	const page = await get("phone");
	assert.equal(page.status, 200);
	assert.match(await page.text(), /Add to Home Screen/);
	assert.doesNotMatch(page.headers.get("content-security-policy") ?? "", /unsafe/);
	const manifest = (await (await get("phone/manifest.webmanifest")).json()) as { start_url: string };
	assert.equal(manifest.start_url, "/x/khosla.ios/phone");
	assert.match((await get("phone-worker.js")).headers.get("content-type") ?? "", /javascript/);
	assert.equal((await get("phone/icon.png")).headers.get("content-type"), "image/png");
	assert.equal((await ask(undefined, "POST", "phone/link", { origin: base() })).status, 401);
	const { json } = await ask(t.token(owner), "POST", "phone/link", { origin: base() });
	assert.match(json.url, /sign-in\/link\/#/);
});

it("opens only a path on this Pi from an alert tap, never another host", async () => {
	const worker = await (await fetch(`${base()}/x/khosla.ios/phone-worker.js`)).text();
	const listeners = new Map<string, (event: unknown) => void>();
	const shown: { data?: { open?: string } }[] = [];
	const opened: string[] = [];
	const self = {
		location: new URL(base()),
		addEventListener: (name: string, listener: (event: unknown) => void) => void listeners.set(name, listener),
		registration: {
			showNotification: async (_title: string, options: { data?: { open?: string } }) => void shown.push(options),
		},
		clients: {
			claim: async () => undefined,
			matchAll: async () => [],
			openWindow: async (url: string) => void opened.push(url),
		},
		navigator: {},
		skipWaiting: async () => undefined,
	};
	runInNewContext(worker, { self, URL });
	const home = "/?app=khosla.ios.app";
	const pushed = async (open: unknown) => {
		const waits: Promise<unknown>[] = [];
		listeners.get("push")!({
			data: { json: () => ({ title: "Pim", body: "Hi", open }) },
			waitUntil: (wait: Promise<unknown>) => void waits.push(wait),
		});
		await Promise.all(waits);
		return shown.at(-1)?.data?.open;
	};
	for (const bad of ["/\t/evil.com", "/\n/evil.com", "/\\evil.com", "//evil.com", "https://evil.com", undefined])
		assert.equal(await pushed(bad), home, `bad open: ${JSON.stringify(bad)}`);
	assert.equal(await pushed("/abc"), "/abc");
	// A tapped alert with no Pim window open opens the same path, never another host.
	const waits: Promise<unknown>[] = [];
	listeners.get("notificationclick")!({
		notification: { close: () => undefined, data: { open: "/\t/evil.com" } },
		waitUntil: (wait: Promise<unknown>) => void waits.push(wait),
	});
	await Promise.all(waits);
	assert.deepEqual(opened, [home]);
});

it("alerts a phone when a session answered or needs the person, never one whose sign-in ended", async () => {
	const phone = newPhone();
	const got: { title: string; body: string; open: string }[] = [];
	const service = createServer((request, response) => {
		const chunks: Buffer[] = [];
		request.on("data", (chunk) => chunks.push(chunk));
		request.on("end", () => {
			got.push(JSON.parse(phone.open(Buffer.concat(chunks))));
			response.writeHead(201).end();
		});
	});
	await new Promise<void>((done) => service.listen(0, "127.0.0.1", done));
	const origin = `http://127.0.0.1:${(service.address() as AddressInfo).port}`;
	process.env.PIM_ALERT_SERVICE = origin;
	process.env.PIM_ALERT_DELAY_MS = "50";
	const until = async (what: string, test: () => boolean) => {
		for (let tries = 0; tries < 300 && !test(); tries++) await new Promise((resolve) => setTimeout(resolve, 100));
		assert.ok(test(), `${what}: ${JSON.stringify(got)} ${JSON.stringify(t.errors)}`);
	};
	try {
		// A real sign-in, whose end must end the alerts.
		const { json } = await ask(t.token(owner), "POST", "phone/link", { origin: base() });
		const link = new URL(json.url);
		await fetch(`${base()}${link.pathname}`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ token: link.hash.slice(1) }),
		});
		const signIns = await t.host.get(SignIns, {}, context);
		const { items } = await signIns.rows.ofPersonByLastUse.page({ person: owner.person }, 10, context);
		const { signIn } = items.find((it) => it.provider === "link")!;
		const endpoint = `${origin}/send/1`;
		await as(owner, async (ctx) => {
			const pim = await held(ctx);
			await assert.rejects(async () => pim.alertsOn({ ...phone.keys, endpoint: "https://example.com/x" }, ctx));
		});
		// Past the page's call: a test's client signs in with a sign-in of its own that Pi doesn't keep.
		const alerts = await t.host.get(Alerts, {}, context);
		await alerts.put({ ...phone.keys, endpoint, person: owner.person, signIn }, context);
		await alerts.hello({ endpoint, person: owner.person }, context);
		await until("the first alert", () => got.length === 1);

		const token = t.token(owner);
		const { id } = (await ask(token, "POST", "sessions", { text: "Plan", requestId: "a" })).json;
		// Read before the answer: seen() stamps now, which a slow run may set past the answer and hide it.
		await as(owner, async (ctx) => markRead(id, Date.now() - 60_000, ctx));
		await until("the answer's alert", () => got.some(({ title, body }) => title === "Plan" && body === "New answer"));
		assert.ok(got.some(({ open }) => open === `/-/session/${id}?app=khosla.ios.app`));

		const code = 'return await tools.pi__things__workspace__ask({ question: "Larch or oak?", choices: ["Larch", "Oak"], why: "" });';
		await script([callAnswer("codemode", { code }), "Asked."]);
		await ask(token, "POST", "sessions", { text: "Choose", requestId: "b" });
		await until("the question's alert", () => got.some(({ body }) => body === "Larch or oak?\nLarch · Oak"));

		await signIns.revoke({ person: owner.person, signIn }, context);
		const before = got.length;
		await script(["Third."]);
		const third = (await ask(token, "POST", "sessions", { text: "After", requestId: "c" })).json.id;
		await as(owner, async (ctx) => (await held(ctx)).seen({ session: third }, ctx));
		await answered(token, third, 1);
		await new Promise((resolve) => setTimeout(resolve, 1_000));
		assert.equal(got.length, before);
	} finally {
		delete process.env.PIM_ALERT_SERVICE;
		delete process.env.PIM_ALERT_DELAY_MS;
		service.close();
	}
});

it("alerts a phone of someone invited to one session", async () => {
	const phone = newPhone();
	const got: { title: string; body: string; open: string }[] = [];
	const service = createServer((request, response) => {
		const chunks: Buffer[] = [];
		request.on("data", (chunk) => chunks.push(chunk));
		request.on("end", () => {
			got.push(JSON.parse(phone.open(Buffer.concat(chunks))));
			response.writeHead(201).end();
		});
	});
	await new Promise<void>((done) => service.listen(0, "127.0.0.1", done));
	const origin = `http://127.0.0.1:${(service.address() as AddressInfo).port}`;
	process.env.PIM_ALERT_SERVICE = origin;
	process.env.PIM_ALERT_DELAY_MS = "50";
	const until = async (what: string, test: () => boolean) => {
		for (let tries = 0; tries < 300 && !test(); tries++) await new Promise((resolve) => setTimeout(resolve, 100));
		assert.ok(test(), `${what}: ${JSON.stringify(got)} ${JSON.stringify(t.errors)}`);
	};
	try {
		const token = t.token(owner);
		const { id } = (await ask(token, "POST", "sessions", { name: "Shared plan", requestId: "a" })).json;
		const pi = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
		const invitee = await person(t, { name: "Invitee", in: [id as WorkspaceId, pi], role: "editor" }, context);
		const chief = await ask(t.token(invitee), "POST", "chief", { spaces: [] });
		assert.equal(chief.status, 200, JSON.stringify([chief.json, t.errors]));
		// Marked read now: the answer written after this counts as new.
		await as(invitee, async (ctx) => markRead(id, Date.now(), ctx));
		const { json } = await ask(t.token(invitee), "POST", "phone/link", { origin: base() });
		const link = new URL(json.url);
		await fetch(`${base()}${link.pathname}`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ token: link.hash.slice(1) }),
		});
		const signIns = await t.host.get(SignIns, {}, context);
		const { items } = await signIns.rows.ofPersonByLastUse.page({ person: invitee.person }, 10, context);
		const { signIn } = items.find((it) => it.provider === "link")!;
		const endpoint = `${origin}/send/invitee`;
		const alerts = await t.host.get(Alerts, {}, context);
		await alerts.put({ ...phone.keys, endpoint, person: invitee.person, signIn }, context);
		await alerts.hello({ endpoint, person: invitee.person }, context);
		await until("the hello alert", () => got.some(({ tag }) => tag === "hello"));
		// Let the follower seed its first look at the session before an answer arrives.
		await new Promise((resolve) => setTimeout(resolve, 1_000));
		await ask(token, "POST", `sessions/${id}/messages`, { text: "Kickoff", requestId: "b" });
		await until("the invitee's answer alert", () => got.some(({ title, body }) => title === "Shared plan" && body === "New answer"));
		// Their phone and chief rows are there before the person goes.
		const rows = (store: string, table: string) =>
			stored(store, table).filter((row) => row.person === invitee.person).length;
		assert.equal(rows("khosla.ios.alerts", "khosla.ios.phones"), 1);
		assert.equal(rows("khosla.ios.chief-store", "khosla.ios.chiefs"), 1);
		// Removing the person cleans up their phones and chief row, and the follower lets go quietly.
		await as(owner, async (ctx) => (await ctx.get(AllPeople, {})).removePerson({ person: invitee.person }, ctx));
		await until(
			"the removed person's phone and chief rows are gone",
			() =>
				rows("khosla.ios.alerts", "khosla.ios.phones") === 0 && rows("khosla.ios.chief-store", "khosla.ios.chiefs") === 0,
		);
		await new Promise((resolve) => setTimeout(resolve, 500));
		assert.deepEqual(t.errors, []);
	} finally {
		delete process.env.PIM_ALERT_SERVICE;
		delete process.env.PIM_ALERT_DELAY_MS;
		service.close();
	}
});

it("prunes a phone when the person loses their role, though the person stays", async () => {
	const phone = newPhone();
	const got: { title: string; body: string; open: string; tag?: string }[] = [];
	const service = createServer((request, response) => {
		const chunks: Buffer[] = [];
		request.on("data", (chunk) => chunks.push(chunk));
		request.on("end", () => {
			got.push(JSON.parse(phone.open(Buffer.concat(chunks))));
			response.writeHead(201).end();
		});
	});
	await new Promise<void>((done) => service.listen(0, "127.0.0.1", done));
	const origin = `http://127.0.0.1:${(service.address() as AddressInfo).port}`;
	process.env.PIM_ALERT_SERVICE = origin;
	process.env.PIM_ALERT_DELAY_MS = "50";
	const until = async (what: string, test: () => boolean) => {
		for (let tries = 0; tries < 300 && !test(); tries++) await new Promise((resolve) => setTimeout(resolve, 100));
		assert.ok(test(), `${what}: ${JSON.stringify(got)} ${JSON.stringify(t.errors)}`);
	};
	try {
		const token = t.token(owner);
		const { id } = (await ask(token, "POST", "sessions", { name: "Shared plan", requestId: "a" })).json;
		const helper = await person(t, { name: "Helper", in: [id as WorkspaceId], role: "editor" }, context);
		const { json } = await ask(t.token(helper), "POST", "phone/link", { origin: base() });
		const link = new URL(json.url);
		await fetch(`${base()}${link.pathname}`, {
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ token: link.hash.slice(1) }),
		});
		const signIns = await t.host.get(SignIns, {}, context);
		const { items } = await signIns.rows.ofPersonByLastUse.page({ person: helper.person }, 10, context);
		const { signIn } = items.find((it) => it.provider === "link")!;
		const endpoint = `${origin}/send/helper`;
		const alerts = await t.host.get(Alerts, {}, context);
		await alerts.put({ ...phone.keys, endpoint, person: helper.person, signIn }, context);
		await alerts.hello({ endpoint, person: helper.person }, context);
		await until("the hello alert", () => got.some(({ tag }) => tag === "hello"));
		const phones = () =>
			stored("khosla.ios.alerts", "khosla.ios.phones").filter((row) => row.person === helper.person);
		assert.equal(phones().length, 1);
		// The role goes, the person stays; the next wake of the alerts loop (a phone writing) prunes their phone.
		await as(owner, async (ctx) => {
			const share = withTicks(await ctx.get(Workspace, { workspace: id as WorkspaceId }), "share")!;
			await share.unsetRole({ party: { kind: "person", person: helper.person } }, ctx);
		});
		await alerts.put({ ...phone.keys, endpoint, person: helper.person, signIn }, context);
		await until("the phone of the person without a role is gone", () => phones().length === 0);
		assert.equal((await ask(token, "GET", "home")).status, 200);
		assert.deepEqual(t.errors, []);
	} finally {
		delete process.env.PIM_ALERT_SERVICE;
		delete process.env.PIM_ALERT_DELAY_MS;
		service.close();
	}
});

it("treats an abort while checking a person's standing as no refusal, so nothing is pruned", async () => {
	const stopped = new AbortController();
	stopped.abort();
	assert.equal(await standingAtPi(t.host, owner.person, stopped.signal), true);
	const running = new AbortController();
	assert.equal(await standingAtPi(t.host, owner.person, running.signal), true);
	const stranger = await person(t, { name: "Passerby" }, context);
	assert.equal(await standingAtPi(t.host, stranger.person, running.signal), false);
});

it("seals a push for one phone, and proves who sends it", () => {
	// Only the browsers' push services are called, over https, with no userinfo and no other port.
	for (const endpoint of [
		"https://fcm.googleapis.com/fcm/send/abc",
		"https://web.push.apple.com/abc",
		"https://updates.push.services.mozilla.com/wpush/v2/x",
		"https://wns2-abc.notify.windows.com/w/?token=x",
	]) assert.equal(isPushService(endpoint), true, endpoint);
	for (const endpoint of [
		"https://storage.googleapis.com/x",
		"https://evilpush.apple.com/x",
		"https://u:p@fcm.googleapis.com/fcm/send/abc",
		"https://fcm.googleapis.com:8443/fcm/send/abc",
		"http://fcm.googleapis.com/fcm/send/abc",
	]) assert.equal(isPushService(endpoint), false, endpoint);
	const phone = newPhone();
	assert.equal(phone.open(seal("Grüße", { ...phone.keys, endpoint: "" })), "Grüße");
	const keys = makeKeys();
	const [, token = "", key = ""] = /^vapid t=(.+), k=(.+)$/.exec(vapid("https://web.push.apple.com/abc", keys, "https://example.com", 9))!;
	assert.equal(key, keys.publicKey);
	const [head, claims, proof] = token.split(".") as [string, string, string];
	assert.deepEqual(JSON.parse(Buffer.from(claims, "base64url").toString()), { aud: "https://web.push.apple.com", exp: 9, sub: "https://example.com" });
	const point = Buffer.from(key, "base64url");
	const jwk = { kty: "EC", crv: "P-256", x: point.subarray(1, 33).toString("base64url"), y: point.subarray(33).toString("base64url") };
	const from = createPublicKey({ format: "jwk", key: jwk });
	assert.ok(verify("sha256", Buffer.from(`${head}.${claims}`), { key: from, dsaEncoding: "ieee-p1363" }, Buffer.from(proof, "base64url")));
});

it("finds a document's steps, with the headings they stand under", () => {
	const text = "# A\n\n## Steps\n- [ ] One\n    - [x] Two\n```\n- [ ] no\n```\n## Empty\n";
	assert.deepEqual(linesOf(text).map((line) => [line.kind, line.line, line.text]), [["heading", 2, "Steps"], ["step", 3, "One"], ["step", 4, "Two"]]);
});

/** A phone's side of web push, written from RFC 8291 apart from the code it checks. */
function newPhone() {
	const own = createECDH("prime256v1");
	const p256dh = own.generateKeys();
	const auth = randomBytes(16);
	const mac = (key: Buffer, data: Buffer) => createHmac("sha256", key).update(data).digest();
	return {
		keys: { p256dh: p256dh.toString("base64url"), auth: auth.toString("base64url") },
		open: (body: Buffer) => {
			const salt = body.subarray(0, 16);
			const theirs = body.subarray(21, 21 + body[20]!);
			const sealed = body.subarray(21 + body[20]!);
			const info = Buffer.concat([Buffer.from("WebPush: info\0"), p256dh, theirs, Buffer.from([1])]);
			const secret = mac(mac(auth, own.computeSecret(theirs)), info);
			const root = mac(salt, secret);
			const key = mac(root, Buffer.from("Content-Encoding: aes128gcm\0\x01")).subarray(0, 16);
			const nonce = mac(root, Buffer.from("Content-Encoding: nonce\0\x01")).subarray(0, 12);
			const cipher = createDecipheriv("aes-128-gcm", key, nonce);
			cipher.setAuthTag(sealed.subarray(-16));
			const text = Buffer.concat([cipher.update(sealed.subarray(0, -16)), cipher.final()]);
			assert.equal(text.at(-1), 2);
			return text.subarray(0, -1).toString();
		},
	};
}

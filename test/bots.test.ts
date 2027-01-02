// The bots jobs routes end to end: jobs listed from howaboua.bots' own `JobsPage` object (its tests' contract, the
// same name, version and shape), cancelled through its own cancel method, and reported unavailable when the bots
// plugin is not there.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, it } from "node:test";
import { fileURLToPath } from "node:url";
import { BACKGROUND_CONTEXT as context, type Ctx, type PiRoamPrincipal, until, type WorkspaceId, withTicks } from "@earendil-works/pi-roam/v1";
import { SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
import { OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import {
	ids,
	owner as machineOwner,
	type PagePerson,
	person,
	TEST_MODEL_PROVIDER,
	testModelProvider,
	type TestServer,
	testServer,
	within,
} from "@earendil-works/pi-roam/v1/testing";
import { JobsPage } from "../bots.ts";
import { Fixture, JobsPage as FixtureJobsPage } from "./fixtures/jobs/contract.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));
const JOBS = fileURLToPath(new URL("./fixtures/jobs/", import.meta.url));

let t: TestServer;
let owner: PagePerson;
let plugin: string;

const bot = (session: string, name: string, about: string) => ({ session, name, about });

const job = (fields: Partial<Record<string, unknown>> = {}) => ({
	id: "j1",
	bot: "bot-1",
	title: "Dig the bed",
	state: "working",
	note: "Two beds along the wall",
	says: "",
	until: 0,
	from: null,
	question: "",
	request: "",
	made: 1_000,
	at: 5_000,
	own: false,
	run: 1,
	idle: 0,
	...fields,
});

before(async () => {
	plugin = await mkdtemp(join(tmpdir(), "ios-bots-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(plugin, name));
	t = await testServer({ plugins: [plugin, JOBS, TEST_MODEL_PROVIDER] }, context);
	owner = await machineOwner(t, context);
	const pi: WorkspaceId = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
	const provider = await testModelProvider(t, { workspace: pi, by: owner, script: ["Hello from Pi."] }, context);
	const one = await t.host.get(OneThing, { kind: SessionDefaultsKind.name }, context);
	const defaults = await until(one.thing, (id) => id !== "", within("Pi's session defaults", context));
	await as(owner, async (ctx) => {
		const ref = await ctx.get(SessionDefaultsKind.contract, {
			workspace: pi,
			thing: ids.thing(defaults, SessionDefaultsKind),
		});
		await withTicks(ref, "edit")!.setFields({ model: { provider, model: ids.model("faux-1"), thinking: "off" } }, ctx);
	});
});

async function as<T>(who: PagePerson, fn: (ctx: Ctx<PiRoamPrincipal>) => Promise<T>): Promise<T> {
	return (await t.client(who, context)).root(fn, context);
}

after(async () => {
	await t?.close(context);
	await rm(plugin, { recursive: true, force: true });
});

const base = (server: TestServer) => `http://127.0.0.1:${server.port}`;

async function ask(server: TestServer, token: string | undefined, method: string, path: string, body?: unknown) {
	const answer = await fetch(`${base(server)}/x/khosla.ios/${path}`, {
		method,
		headers: { "content-type": "application/json", ...(token === undefined ? {} : { authorization: `Bearer ${token}` }) },
		...(body === undefined ? {} : { body: JSON.stringify(body) }),
	});
	// biome-ignore lint/suspicious/noExplicitAny: a test reads the wire
	return { status: answer.status, json: (await answer.json().catch(() => null)) as any };
}

it("the copied contract is the bots plugin's JobsPage declaration", () => {
	assert.equal(JobsPage.name, FixtureJobsPage.name);
	assert.equal(JobsPage.version, FixtureJobsPage.version);
	assert.equal(JobsPage.fingerprint, FixtureJobsPage.fingerprint);
});

it("lists the bots' jobs with their bot and cancel state, and cancels one through the plugin", async () => {
	const token = t.token(owner);
	const jobs = async () => {
		const { status, json } = await ask(t, token, "GET", "bots/jobs");
		assert.equal(status, 200, JSON.stringify([json, t.errors]));
		return json;
	};
	const set = async (data: {
		jobs: ReturnType<typeof job>[];
		bots: { session: string; name: string; about: string }[];
		free: string[];
	}) => {
		await as(owner, async (ctx) => {
			const ref = await ctx.get(Fixture, {});
			await ref.set(data as never, ctx);
		});
	};
	// Nobody is there to answer yet: an available, empty list.
	assert.deepEqual(await jobs(), { available: true, bots: [], free: [], jobs: [] });

	await set({
		bots: [bot("bot-1", "Scout", "Watches CI"), bot("bot-2", "Gardener", "Beds")],
		free: [],
		jobs: [
			job(),
			job({
				id: "j2",
				bot: "bot-2",
				title: "Order timber",
				state: "waiting",
				says: "Which timber yard?",
				request: "req-1",
				question: "q-1",
				from: "chat-1",
				at: 6_000,
			}),
			job({ id: "j3", bot: "bot-2", title: "Check seedlings", state: "sleeping", says: "Back after the night", until: 9_000, at: 7_000 }),
			job({ id: "j4", title: "Look for ideas", own: true, at: 8_000 }),
			job({ id: "j5", title: "Old job", state: "done", says: "Done", at: 2_000 }),
			job({ id: "j6", bot: "bot-2", title: "Broken job", state: "failed", says: "It failed", at: 2_500 }),
		],
	});
	const listed = await jobs();
	assert.equal(listed.available, true);
	assert.deepEqual(listed.bots, [
		bot("bot-1", "Scout", "Watches CI"),
		bot("bot-2", "Gardener", "Beds"),
	]);
	assert.equal(listed.jobs.length, 6);
	assert.deepEqual(listed.jobs[0], {
		id: "j1",
		bot: "bot-1",
		botName: "Scout",
		title: "Dig the bed",
		state: "working",
		note: "Two beds along the wall",
		says: "",
		until: 0,
		from: null,
		request: "",
		own: false,
		paused: false,
		made: 1_000,
		updatedAt: 5_000,
	});
	// A waiting job carries its question and the Inbox request waiting for the answer; a bot's name joins the list.
	const waiting = listed.jobs.find((row: { id: string }) => row.id === "j2");
	assert.deepEqual([waiting.botName, waiting.state, waiting.says, waiting.request, waiting.from], [
		"Gardener",
		"waiting",
		"Which timber yard?",
		"req-1",
		"chat-1",
	]);
	// Its own idea is paused while nobody has left the project; a bot that got free time goes on.
	assert.equal(listed.jobs.find((row: { id: string }) => row.id === "j4").paused, true);
	await set({
		bots: [bot("bot-1", "Scout", "Watches CI")],
		free: ["bot-1"],
		jobs: [job({ id: "j4", title: "Look for ideas", own: true, at: 8_000 })],
	});
	const free = await jobs();
	assert.equal(free.jobs[0].paused, false);
	assert.deepEqual(free.free, ["bot-1"]);

	// Cancel goes through the plugin's own method: the job is gone from its state, and the route says so plainly.
	assert.equal((await ask(t, token, "POST", "bots/jobs/j4/cancel", {})).status, 200);
	assert.deepEqual((await jobs()).jobs, []);
	const gone = await ask(t, token, "POST", "bots/jobs/j4/cancel", {});
	assert.equal(gone.status, 400);
	assert.equal(gone.json.error, "That job is gone");
	const bad = await ask(t, token, "POST", "bots/jobs/bad%20id/cancel", {});
	assert.equal(bad.status, 400);
	assert.equal(bad.json.error, "ios: no such job");

	// Signed out: nothing is listed, nothing is cancelled.
	assert.equal((await ask(t, undefined, "GET", "bots/jobs")).status, 401);
	assert.equal((await ask(t, undefined, "POST", "bots/jobs/j4/cancel", {})).status, 401);
});

it("waits for the plugin's async visibility on a fresh object: lists jobs and cancels after shown lands", async () => {
	const token = t.token(owner);
	await as(owner, async (ctx) => {
		const ref = await ctx.get(Fixture, {});
		await ref.set(
			{
				delay: 50,
				bots: [bot("bot-1", "Scout", "Watches CI")],
				// bot-2 is free in the store but not visible to this person: dropped from the answer.
				free: ["bot-1", "bot-2"],
				jobs: [
					job({ id: "j8", bot: "bot-1", title: "Water the beds", at: 9_000 }),
					job({ id: "j9", bot: "ghost", title: "Ghost job", at: 9_500 }),
				],
			} as never,
			ctx,
		);
	});
	const listed = await ask(t, token, "GET", "bots/jobs");
	assert.equal(listed.status, 200, JSON.stringify([listed.json, t.errors]));
	assert.equal(listed.json.available, true);
	assert.deepEqual(listed.json.bots, [bot("bot-1", "Scout", "Watches CI")]);
	assert.deepEqual(listed.json.free, ["bot-1"]);
	assert.deepEqual(
		listed.json.jobs.map((row: { id: string }) => row.id),
		["j8", "j9"],
	);
	// A job whose bot is not listed carries no `botName`, so the app falls back to its own lookup.
	const ghost = listed.json.jobs.find((row: { id: string }) => row.id === "j9");
	assert.equal(ghost.bot, "ghost");
	assert.equal(Object.hasOwn(ghost, "botName"), false);
	// Cancel makes a fresh reference too: it must settle before the plugin's own cancel reads its shown state.
	const cancelled = await ask(t, token, "POST", "bots/jobs/j8/cancel", {});
	assert.equal(cancelled.status, 200, JSON.stringify([cancelled.json, t.errors]));
	const after = await ask(t, token, "GET", "bots/jobs");
	assert.equal(after.status, 200, JSON.stringify([after.json, t.errors]));
	assert.deepEqual(
		after.json.jobs.map((row: { id: string }) => row.id),
		["j9"],
	);
});

it("reports the bots as unavailable when the bots plugin is not there, and refuses a cancel", async () => {
	const bare = await mkdtemp(join(tmpdir(), "ios-bots-bare-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(bare, name));
	const server = await testServer({ plugins: [bare, TEST_MODEL_PROVIDER] }, context);
	try {
		const who = await machineOwner(server, context);
		const token = server.token(who);
		const listed = await ask(server, token, "GET", "bots/jobs");
		assert.equal(listed.status, 200, JSON.stringify([listed.json, server.errors]));
		assert.deepEqual(listed.json, { available: false, bots: [], free: [], jobs: [] });
		const cancelled = await ask(server, token, "POST", "bots/jobs/j1/cancel", {});
		assert.equal(cancelled.status, 403);
		assert.match(cancelled.json.error, /installed or running/);
		// A person who is not the owner still gets the honest answer.
		const other = await person(server, { name: "Other" }, context);
		assert.equal((await ask(server, server.token(other), "GET", "bots/jobs")).json.available, false);
	} finally {
		await server.close(context);
		await rm(bare, { recursive: true, force: true });
	}
});

it("reports a different jobs contract as contract_mismatch: unavailable on GET, a named refusal on cancel", async () => {
	const mismatch = fileURLToPath(new URL("./fixtures/jobs-mismatch/", import.meta.url));
	const pluginDir = await mkdtemp(join(tmpdir(), "ios-bots-mismatch-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(pluginDir, name));
	const server = await testServer({ plugins: [pluginDir, mismatch, TEST_MODEL_PROVIDER] }, context);
	try {
		const who = await machineOwner(server, context);
		const token = server.token(who);
		const listed = await ask(server, token, "GET", "bots/jobs");
		assert.equal(listed.status, 200, JSON.stringify([listed.json, server.errors]));
		assert.deepEqual(listed.json, { available: false, bots: [], free: [], jobs: [] });
		const cancelled = await ask(server, token, "POST", "bots/jobs/j1/cancel", {});
		assert.equal(cancelled.status, 403);
		assert.match(cancelled.json.error, /different jobs contract/);
		assert.doesNotMatch(cancelled.json.error, /installed or running/);
	} finally {
		await server.close(context);
		await rm(pluginDir, { recursive: true, force: true });
	}
});

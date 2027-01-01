// The widget routes and a widget's send, end to end: a real Pi Roam server with this plugin and a faux model, driven
// over HTTP as the app does.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, it } from "node:test";
import { fileURLToPath } from "node:url";
import {
	BACKGROUND_CONTEXT as context,
	type Ctx,
	type PiRoamPrincipal,
	until,
	Workspace,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { WidgetKind, type WidgetId } from "@earendil-works/pi-roam/v1/html-widgets";
import { OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import { SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
import { MySignIns } from "@earendil-works/pi-roam/v1/sign-in";
import {
	callAnswer,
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
import { itemsOf } from "../transcript.ts";

const ROOT = fileURLToPath(new URL("../", import.meta.url));

/** The widget's HTML: one paragraph and a script, as an agent writes one. */
const HTML = "<!doctype html><p id=\"hi\">hi</p><script>document.title = 'ok'</script>";

let t: TestServer;
let owner: PagePerson;
let plugin: string;

before(async () => {
	// A folder of its own: a test server refuses a plugin with Pi Roam's own plugins below it (`node_modules`).
	plugin = await mkdtemp(join(tmpdir(), "ios-widgets-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(plugin, name));
	t = await testServer({ plugins: [plugin, TEST_MODEL_PROVIDER] }, context);
	owner = await machineOwner(t, context);
	// New sessions run on a model answering each message in turn.
	const pi: WorkspaceId = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
	const provider = await testModelProvider(t, { workspace: pi, by: owner, script: ["Hello from Pi.", "Noted."] }, context);
	const one = await t.host.get(OneThing, { kind: SessionDefaultsKind.name }, context);
	const defaults = await until(one.thing, (id) => id !== "", within("Pi's session defaults", context));
	await (await t.client(owner, context)).root(async (ctx) => {
		const ref = await ctx.get(SessionDefaultsKind.contract, { workspace: pi, thing: ids.thing(defaults, SessionDefaultsKind) });
		await withTicks(ref, "edit")!.setFields({ model: { provider, model: ids.model("faux-1"), thinking: "off" } }, ctx);
	}, context);
});

after(async () => {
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
		headers: { "content-type": "application/json", ...(token === undefined ? {} : { authorization: `Bearer ${token}` }) },
		...(body === undefined ? {} : { body: JSON.stringify(body) }),
	});
	// biome-ignore lint/suspicious/noExplicitAny: a test reads the wire
	return { status: answer.status, json: (await answer.json().catch(() => null)) as any };
}

/**
 * A token of the sign-in plugin's own sign-ins (a device link redeemed), as the app signs in: only those have a sign-in
 * row, which the widget frame's one-time address is checked against.
 */
async function deviceToken(): Promise<string> {
	const { url } = await as(owner, async (ctx) => (await ctx.get(MySignIns, {})).linkDevice({ origin: base() }, ctx));
	const link = new URL(url);
	const answer = await fetch(`${base()}${link.pathname}`, {
		method: "POST",
		headers: { "content-type": "application/json" },
		body: JSON.stringify({ token: link.hash.slice(1) }),
	});
	const { token } = (await answer.json()) as { token: string };
	return token;
}

/** Session `id` once its agent answered `count` times and rests. */
async function answered(token: string, id: string, count: number) {
	for (let tries = 0; tries < 150; tries++) {
		const { json } = await ask(token, "GET", `sessions/${id}`);
		const answers = json.items.filter((item: { kind: string }) => item.kind === "answer");
		if (answers.length >= count && !json.working) return json;
		await new Promise((resolve) => setTimeout(resolve, 100));
	}
	throw new Error(`no ${count} answers`);
}

it("lists a session's widgets, frames a version under the widget route's policy, and draws its send in the transcript", async () => {
	const token = await deviceToken();
	const made = await ask(token, "POST", "sessions", { text: "Track the beds", requestId: "a" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const session = made.json.id as string;
	await answered(token, session, 1);
	const widget = await as(owner, async (ctx) => {
		const ref = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Beds", input: { html: HTML } }, ctx);
		return out.thing;
	});

	// The session's widgets: its own, with the newest version and the errors that version reported (none yet).
	const listed = await ask(token, "GET", `sessions/${session}/widgets`);
	assert.equal(listed.status, 200, JSON.stringify([listed.json, t.errors]));
	assert.deepEqual(listed.json, { widgets: [{ id: widget, name: "Beds", version: 1, errors: 0 }] });

	// A version's one-time address: the widgets plugin's own frame route, signed in as the person asking.
	const frame = await ask(token, "GET", `sessions/${session}/widgets/${widget}/frame`);
	assert.equal(frame.status, 200, JSON.stringify([frame.json, t.errors]));
	assert.equal(frame.json.version, 1);
	// The frame carries the newest version and its errors too: a card needs no second request for them.
	assert.equal(frame.json.newestVersion, 1);
	assert.equal(frame.json.errors, 0);
	const url = new URL(frame.json.url, base());
	assert.equal(url.pathname, `/x/pi.html-widgets/frame/${session}/${widget}/1`);
	assert.ok(url.searchParams.get("pi-roam-token"), frame.json.url);
	// Loading it serves the widget in its sandboxed frame: the bridge in front, the policy that makes an opaque origin.
	const page = await fetch(url);
	assert.equal(page.status, 200);
	const policy = page.headers.get("content-security-policy") ?? "";
	assert.match(policy, /sandbox allow-scripts allow-modals/);
	assert.doesNotMatch(policy, /allow-same-origin/);
	const body = await page.text();
	assert.ok(body.includes('<p id="hi">hi</p>'), "the widget's own HTML is served");
	assert.ok(body.includes('channel = "pi.html-widgets"'), "the bridge is in front of it");
	// One-time: the address does not open a second time.
	const again = await fetch(url);
	assert.notEqual(again.status, 200);

	// A version the widget doesn't have, and an address that is no version: refused.
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${widget}/frame?version=9`)).status, 400);
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${widget}/frame?version=1.5`)).status, 400);
	// A widget not living in this session: not framed through it, whether it does not exist or lives above it.
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/nope/frame`)).status, 403);
	const above = await as(owner, async (ctx) => {
		const sessionRef = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const ref = await ctx.get(Workspace, { workspace: sessionRef.info.value.parent! });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Above", input: { html: HTML } }, ctx);
		return out.thing;
	});
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${above}/frame`)).status, 403);

	// A value the widget's frame sent (`pi.send`): the agent reads it, the app draws the widget and the value.
	const sent = await as(owner, async (ctx) => {
		const ref = await ctx.get(WidgetKind.contract, { workspace: session as WorkspaceId, thing: widget as WidgetId });
		await (ref as unknown as { send: (args: unknown, ctx: unknown) => Promise<unknown> }).send(
			{ version: 1, json: '{"beds":3}', requestId: "w1" },
			ctx,
		);
		return "sent";
	});
	assert.equal(sent, "sent");
	const later = await answered(token, session, 2);
	const item = later.items.find((it: { kind: string }) => it.kind === "widget");
	assert.deepEqual(item, {
		kind: "widget",
		id: item.id,
		author: owner.name,
		mine: true,
		widget,
		name: "Beds",
		version: 1,
		json: '{"beds":3}',
	});
	// And the words the agent was sent are not drawn as a message of the person's beside it.
	assert.ok(!later.items.some((it: { kind: string; text?: string }) => it.kind === "input" && (it.text ?? "").includes("widget-send")));

	// Someone who is not in the session sees none of it, and nobody at all without a sign-in.
	const stranger = t.token(await person(t, { name: "Stranger" }, context));
	assert.equal((await ask(stranger, "GET", `sessions/${session}/widgets`)).status, 403);
	assert.equal((await ask(stranger, "GET", `sessions/${session}/widgets/${widget}/frame`)).status, 403);
	assert.equal((await ask(undefined, "GET", `sessions/${session}/widgets`)).status, 401);
});

it("keeps a widget's items as the transcript's own", () => {
	// The item shape the app decodes is the one the plugin writes; `itemsOf` is the one place it is made.
	const items = itemsOf([
		{
			id: 7,
			conversationId: "1",
			kind: "pi.html-widgets.send",
			data: { harness: "drawn", author: { kind: "person", person: "p1", name: "Goku" }, drawn: { widget: "w", name: "N", version: 3, json: "{}" } },
			model: [{ role: "user", content: [{ type: "text", text: "who:" }, { type: "text", text: "<widget-send>{}</widget-send>" }], timestamp: 1 }],
		},
	] as never, "p1");
	assert.deepEqual(items, [{ kind: "widget", id: "7", author: "Goku", mine: true, widget: "w", name: "N", version: 3, json: "{}" }]);
});

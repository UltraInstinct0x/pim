// The widget routes and a widget's send, end to end: a real Pi Roam server with this plugin and a faux model, driven
// over HTTP as the app does.

import assert from "node:assert/strict";
import { cp, mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, it } from "node:test";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";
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
	const provider = await testModelProvider(t, { workspace: pi, by: owner, script: Array.from({ length: 12 }, (_, i) => `Hello from Pi (${i + 1}).`) }, context);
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
	assert.deepEqual(listed.json, { widgets: [{ id: widget, name: "Beds", version: 1, errors: 0, eligible: false }] });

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


it("bridges a widget to the app: state routes, send route, and a signed one-time host page", async () => {
	const token = await deviceToken();
	const made = await ask(token, "POST", "sessions", { text: "Bridge the widget", requestId: "b" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const session = made.json.id as string;
	await answered(token, session, 1);
	const widget = await as(owner, async (ctx) => {
		const ref = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Switch", input: { html: HTML } }, ctx);
		return out.thing;
	});

	// The widget's state starts empty at revision 0 and reads as the person reading the widget.
	const empty = await ask(token, "GET", `sessions/${session}/widgets/${widget}/state`);
	assert.equal(empty.status, 200, JSON.stringify([empty.json, t.errors]));
	assert.deepEqual(empty.json, { value: {}, revision: 0 });

	// A frame's change (\`pi.state.change\` ops) applies and answers the revision that holds it.
	const changed = await ask(token, "POST", `sessions/${session}/widgets/${widget}/state`, { ops: [["s", ["on"], true]] });
	assert.equal(changed.status, 200, JSON.stringify([changed.json, t.errors]));
	assert.deepEqual(changed.json, { revision: 1 });
	assert.deepEqual((await ask(token, "GET", `sessions/${session}/widgets/${widget}/state`)).json, {
		value: { on: true },
		revision: 1,
	});
	const next = await ask(token, "POST", `sessions/${session}/widgets/${widget}/state`, { ops: [["s", ["count"], 2]] });
	assert.equal(next.status, 200, JSON.stringify([next.json, t.errors]));
	assert.deepEqual(next.json, { revision: 2 });
	assert.deepEqual((await ask(token, "GET", `sessions/${session}/widgets/${widget}/state`)).json, {
		value: { on: true, count: 2 },
		revision: 2,
	});
	// Malformed changes and ops the store refuses (Delta's validator's own checks) change nothing.
	for (const body of [{}, { ops: [] }, { ops: "x" }, { ops: [["nope"]] }, { ops: [["s", ["__proto__", "polluted"], true]] }]) {
		const refused = await ask(token, "POST", `sessions/${session}/widgets/${widget}/state`, body);
		assert.equal(refused.status, 400, JSON.stringify([body, refused.json]));
	}

	// A frame's send (\`pi.send\`) reaches the agent as the widget's value in the transcript.
	const sent = await ask(token, "POST", `sessions/${session}/widgets/${widget}/send`, {
		version: 1,
		json: '{"on":true}',
		requestId: "s1",
	});
	assert.equal(sent.status, 200, JSON.stringify([sent.json, t.errors]));
	assert.deepEqual(sent.json, {});
	const later = await answered(token, session, 2);
	const item = later.items.find((it: { kind: string }) => it.kind === "widget");
	assert.equal(item.widget, widget);
	assert.equal(item.json, '{"on":true}');
	for (const body of [
		{},
		{ version: 1, json: "", requestId: "x" },
		{ version: 0, json: "{}", requestId: "x" },
		{ version: 1, json: "{}" },
		{ version: 1, json: "x".repeat(64 * 1024 + 1), requestId: "x" },
	]) {
		assert.equal((await ask(token, "POST", `sessions/${session}/widgets/${widget}/send`, body)).status, 400, JSON.stringify(body));
	}

	// The host page's signed address: a one-time URL for the wrapper page, which embeds a fresh frame address.
	const view = await ask(token, "GET", `sessions/${session}/widgets/${widget}/view-url?version=1`);
	assert.equal(view.status, 200, JSON.stringify([view.json, t.errors]));
	assert.equal(view.json.version, 1);
	assert.equal(view.json.widget, widget);
	assert.equal(view.json.session, session);
	assert.equal(view.json.newestVersion, 1);
	assert.equal(view.json.errors, 0);
	const host = new URL(view.json.url, base());
	assert.equal(host.pathname, `/x/khosla.ios/widget-host/${session}/${widget}/1`);
	assert.ok(host.searchParams.get("pi-roam-token"), view.json.url);
	assert.ok(!view.json.url.includes(token), "the signed address carries no bearer token");
	const page = await fetch(host);
	assert.equal(page.status, 200, `host page answered ${page.status}`);
	const policy = page.headers.get("content-security-policy") ?? "";
	assert.match(policy, /default-src 'none'/);
	assert.match(policy, /script-src 'nonce-/);
	assert.match(policy, /frame-src 'self'/);
	assert.match(policy, /frame-ancestors 'none'/);
	const html = await page.text();
	const frame = /"frame":"([^"]+)"/.exec(html)?.[1] ?? "";
	assert.ok(frame.startsWith(`/x/pi.html-widgets/frame/${session}/${widget}/1?pi-roam-token=`), frame);
	assert.ok(html.includes('<iframe id="w"'), "the page keeps its frame element; the script sets its one signed address");
	assert.ok(html.includes("piWidget"), "the page's bridge talks to the app");
	assert.ok(html.includes("__piWidgetState"), "the page carries pi.state's module");
	assert.ok(!html.includes(token), "the page carries no bearer token");
	// The frame the page embeds opens once, under the widgets plugin's sandbox and bridge.
	const framed = await fetch(new URL(frame, base()));
	assert.equal(framed.status, 200);
	assert.match(framed.headers.get("content-security-policy") ?? "", /sandbox allow-scripts allow-modals/);
	assert.ok((await framed.text()).includes('channel = "pi.html-widgets"'), "the frame's bridge is in front");
	// The page's own address is single-use; versions are checked before one is signed; no version: the newest.
	assert.notEqual((await fetch(host)).status, 200);
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${widget}/view-url?version=9`)).status, 400);
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${widget}/view-url?version=1.5`)).status, 400);
	const newest = await ask(token, "GET", `sessions/${session}/widgets/${widget}/view-url`);
	assert.equal(newest.status, 200, JSON.stringify([newest.json, t.errors]));
	assert.equal(newest.json.version, 1);

	// A widget not living in the session is not bridged through it.
	const above = await as(owner, async (ctx) => {
		const sessionRef = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const ref = await ctx.get(Workspace, { workspace: sessionRef.info.value.parent! });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Above", input: { html: HTML } }, ctx);
		return out.thing;
	});
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${above}/state`)).status, 403);
	assert.equal((await ask(token, "POST", `sessions/${session}/widgets/${above}/state`, { ops: [["s", ["x"], 1]] })).status, 403);
	assert.equal(
		(await ask(token, "POST", `sessions/${session}/widgets/${above}/send`, { version: 1, json: "{}", requestId: "x" })).status,
		403,
	);
	assert.equal((await ask(token, "GET", `sessions/${session}/widgets/${above}/view-url`)).status, 403);

	// Someone who is not in the session sees and does none of it; nobody without a sign-in does anything either.
	const stranger = t.token(await person(t, { name: "Outsider" }, context));
	for (const [method, routePath, body] of [
		["GET", `sessions/${session}/widgets/${widget}/state`, undefined],
		["POST", `sessions/${session}/widgets/${widget}/state`, { ops: [["s", ["x"], 1]] }],
		["POST", `sessions/${session}/widgets/${widget}/send`, { version: 1, json: "{}", requestId: "x" }],
		["GET", `sessions/${session}/widgets/${widget}/view-url`, undefined],
	] as const) {
		assert.equal((await ask(stranger, method, routePath, body)).status, 403, `stranger ${method} ${routePath}`);
		assert.equal((await ask(undefined, method, routePath, body)).status, 401, `nobody ${method} ${routePath}`);
	}
});


it("relays the widget frame's bridge through the host page's script to the app and back", async () => {
	const token = await deviceToken();
	const made = await ask(token, "POST", "sessions", { requestId: "bridge-script" });
	assert.equal(made.status, 200, JSON.stringify(made.json));
	const session = made.json.id as string;
	const widget = await as(owner, async (ctx) => {
		const ref = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Dials", input: { html: HTML } }, ctx);
		return out.thing;
	});
	const view = await ask(token, "GET", `sessions/${session}/widgets/${widget}/view-url`);
	assert.equal(view.status, 200, JSON.stringify([view.json, t.errors]));
	const html = await (await fetch(new URL(view.json.url, base()))).text();
	const script = /<script nonce="[^"]*">([\s\S]*?)<\/script>/.exec(html)?.[1];
	assert.ok(script, "the host page has its bridge script");
	assert.equal(script.match(/<\/script/g), null, "the script's own text cannot close its element");

	// Run the host page's script in a fresh JavaScript realm with a frame, a document and the app's message handler.
	// Messages cross the script's own JavaScript realm: kept as plain JSON so the test compares values, not prototypes.
	const plain = (message: unknown): unknown => JSON.parse(JSON.stringify(message));
	// biome-ignore lint/suspicious/noExplicitAny: a test harness for the page's script reads its messages
	const posted: any[] = [];
	// biome-ignore lint/suspicious/noExplicitAny: a test harness for the page's script reads its requests
	const native: any[] = [];
	const listeners: ((event: { source: unknown; data: unknown }) => void)[] = [];
	const frame = { contentWindow: { postMessage: (message: unknown) => posted.push(plain(message)) }, style: {} as Record<string, string> };
	const sandbox: Record<string, unknown> = {
		location: { hash: "#card" },
		document: {
			readyState: "complete",
			documentElement: { className: "" },
			getElementById: (id: string) => (id === "w" ? frame : null),
		},
		addEventListener: (name: string, handler: (event: { source: unknown; data: unknown }) => void) => {
			if (name === "message") listeners.push(handler);
		},
		webkit: { messageHandlers: { piWidget: { postMessage: (message: unknown) => native.push(plain(message)) } } },
	};
	runInNewContext("window = globalThis;", sandbox);
	runInNewContext(script, sandbox);
	const framePath = /"frame":"([^"]+)"/.exec(html)?.[1] ?? "";
	assert.ok(framePath.startsWith(`/x/pi.html-widgets/frame/${session}/${widget}/`), framePath);
	// Card/full are the host page's own hints: the frame keeps its plain signed address, no fragment.
	assert.equal(frame.src, framePath, "a card host page does not pass its own hash to the widget frame");
	// biome-ignore lint/suspicious/noExplicitAny: the page's piHost is what the app calls
	const host = (sandbox as any).piHost as { settle: (request: string, ok: boolean, payload: unknown) => void };
	const fromFrame = (data: unknown, source: unknown = frame.contentWindow) => {
		for (const handler of listeners) handler({ source, data });
	};
	const settle = async (request: string, ok: boolean, payload: unknown) => {
		host.settle(request, ok, payload);
		await new Promise((resolve) => setTimeout(resolve, 0));
	};
	const tick = () => new Promise((resolve) => setTimeout(resolve, 0));

	// A ready frame gets pi.state's module, who is looking, and the first state ask.
	fromFrame({ channel: "pi.html-widgets", kind: "ready" });
	assert.equal(posted[0].channel, "pi.html-widgets");
	assert.equal(posted[0].kind, "state-module");
	assert.ok(typeof posted[0].code === "string" && posted[0].code.includes("__piWidgetState"));
	assert.equal(posted[1].kind, "presence");
	assert.equal(posted[1].people[0].me, true);
	assert.equal(posted[1].people[0].name, owner.name);
	assert.equal(native[0].kind, "state");
	assert.equal(typeof native[0].request, "string");
	await settle(native[0].request, true, { value: { count: 2 }, revision: 4 });
	assert.deepEqual(posted.at(-1), { channel: "pi.html-widgets", kind: "state", value: { count: 2 }, revision: 4 });
	// A repeated ready is ignored: one document asks for its state once.
	const readyPosted = posted.length;
	const readyNative = native.length;
	fromFrame({ channel: "pi.html-widgets", kind: "ready" });
	await tick();
	assert.equal(posted.length, readyPosted);
	assert.equal(native.length, readyNative);

	// pi.send: the app's send request, answered into the frame as sent (delivered or refused).
	fromFrame({ channel: "pi.html-widgets", kind: "send", id: "s1", json: '{"n":1}' });
	await tick();
	assert.deepEqual(native.at(-1), { kind: "send", request: native.at(-1).request, id: "s1", json: '{"n":1}' });
	await settle(native.at(-1).request, true, {});
	assert.deepEqual(posted.at(-1), { channel: "pi.html-widgets", kind: "sent", id: "s1", ok: true });
	fromFrame({ channel: "pi.html-widgets", kind: "send", id: "s2", json: "{}" });
	await tick();
	await settle(native.at(-1).request, false, { error: "html-widgets: refused" });
	assert.deepEqual(posted.at(-1), {
		channel: "pi.html-widgets",
		kind: "sent",
		id: "s2",
		ok: false,
		error: "html-widgets: refused",
	});

	// pi.state.change: the app's change request, the revision into the frame, then the state it holds.
	fromFrame({ channel: "pi.html-widgets", kind: "change", id: "c1", ops: [["s", ["count"], 3]] });
	await tick();
	assert.equal(native.at(-1).kind, "change");
	assert.deepEqual(native.at(-1).ops, [["s", ["count"], 3]]);
	await settle(native.at(-1).request, true, { revision: 5 });
	assert.deepEqual(posted.at(-1), { channel: "pi.html-widgets", kind: "changed", id: "c1", ok: true, revision: 5 });
	assert.equal(native.at(-1).kind, "state");
	await settle(native.at(-1).request, true, { value: { count: 3 }, revision: 5 });
	assert.deepEqual(posted.at(-1), { channel: "pi.html-widgets", kind: "state", value: { count: 3 }, revision: 5 });
	fromFrame({ channel: "pi.html-widgets", kind: "change", id: "c2", ops: [["d", ["count"]]] });
	await tick();
	await settle(native.at(-1).request, false, { error: "ios: the state change: no" });
	assert.deepEqual(posted.at(-1), {
		channel: "pi.html-widgets",
		kind: "changed",
		id: "c2",
		ok: false,
		error: "ios: the state change: no",
	});

	// pi.presence.set comes back in the presence list as this viewer's live value.
	fromFrame({ channel: "pi.html-widgets", kind: "presence-set", json: '{"cursor":7}' });
	assert.equal(posted.at(-1).kind, "presence");
	assert.deepEqual(posted.at(-1).people[0].value, { cursor: 7 });

	// In card mode the frame's content height sizes the iframe.
	fromFrame({ channel: "pim-host", kind: "height", height: 321 });
	assert.equal(frame.style.height, "321px");

	// Opened with #snapshot, the host page passes the fragment to the widget frame's address (client-side only).
	const snapshotFrame = { contentWindow: { postMessage: () => {} }, style: {} as Record<string, string> };
	const snapshotSandbox: Record<string, unknown> = {
		location: { hash: "#snapshot" },
		document: {
			readyState: "complete",
			documentElement: { className: "" },
			getElementById: (id: string) => (id === "w" ? snapshotFrame : null),
		},
		addEventListener: () => {},
		webkit: { messageHandlers: { piWidget: { postMessage: () => {} } } },
	};
	runInNewContext("window = globalThis;", snapshotSandbox);
	runInNewContext(script, snapshotSandbox);
	assert.equal(snapshotFrame.src, `${framePath}#snapshot`, "the snapshot fragment reaches the widget frame, and only that fragment");

	// Messages from anywhere else, and malformed or oversized ones, reach nothing.
	const before = native.length;
	fromFrame({ channel: "pi.html-widgets", kind: "send", id: "x", json: "{}" }, {});
	fromFrame({ kind: "send", id: "x", json: "{}" });
	fromFrame({ channel: "pi.html-widgets", kind: "send", id: "x", json: "x".repeat(65_537) });
	fromFrame({ channel: "pi.html-widgets", kind: "change", id: "x", ops: [] });
	fromFrame({ channel: "pim-host", kind: "height", height: "huge" });
	assert.equal(native.length, before);
	assert.equal(frame.style.height, "321px");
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

// Session widget sources: the manifest in a widget's state, its resolved Genui JSON, the catalog route and the
// per-widget source route, end to end against a real Pi Roam server.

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
import { WidgetKind } from "@earendil-works/pi-roam/v1/html-widgets";
import { OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import { SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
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

const ROOT = fileURLToPath(new URL("../", import.meta.url));
const HTML = '<!doctype html><p id="secret-html">hi</p><script>document.title = "ok"</script>';

let t: TestServer;
let owner: PagePerson;
let plugin: string;
let token: string;

before(async () => {
	plugin = await mkdtemp(join(tmpdir(), "ios-sources-"));
	for (const name of await readdir(ROOT))
		if (/\.(ts|json|md)$/.test(name) && name !== "package-lock.json") await cp(join(ROOT, name), join(plugin, name));
	t = await testServer({ plugins: [plugin, TEST_MODEL_PROVIDER] }, context);
	owner = await machineOwner(t, context);
	token = t.token(owner);
	const pi: WorkspaceId = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
	const provider = await testModelProvider(
		t,
		{ workspace: pi, by: owner, script: Array.from({ length: 4 }, (_, i) => `Hello from Pi (${i + 1}).`) },
		context,
	);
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

async function ask(whoToken: string | undefined, method: string, path: string, body?: unknown) {
	const answer = await fetch(`${base()}/x/khosla.ios/${path}`, {
		method,
		headers: { "content-type": "application/json", ...(whoToken === undefined ? {} : { authorization: `Bearer ${whoToken}` }) },
		...(body === undefined ? {} : { body: JSON.stringify(body) }),
	});
	// biome-ignore lint/suspicious/noExplicitAny: a test reads the wire
	return { status: answer.status, json: (await answer.json().catch(() => null)) as any };
}

async function makeSession(requestId: string): Promise<string> {
	const made = await ask(token, "POST", "sessions", { requestId });
	assert.equal(made.status, 200, JSON.stringify([made.json, t.errors]));
	return made.json.id as string;
}

async function makeWidget(session: string, name: string): Promise<string> {
	return as(owner, async (ctx) => {
		const ref = await ctx.get(Workspace, { workspace: session as WorkspaceId });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name, input: { html: HTML } }, ctx);
		return out.thing;
	});
}

async function setState(session: string, widget: string, value: Record<string, unknown>): Promise<number> {
	const ops = Object.entries(value).map(([key, entry]) => ["s", [key], entry]);
	const changed = await ask(token, "POST", `sessions/${session}/widgets/${widget}/state`, { ops });
	assert.equal(changed.status, 200, JSON.stringify([changed.json, t.errors]));
	return changed.json.revision as number;
}

const budgetManifest = () => ({
	schema: 1,
	title: "  Budget  ",
	families: ["small", "medium"],
	state: "summary",
	view: {
		title: "Budget",
		items: [
			{ type: "stat", label: "Spent", value: { $: "spent" }, delta: { $: "delta" } },
			{ type: "stat", label: "Left", value: { $: "left" }, delta: { $: "missing" } },
			{ type: "badge", label: { $: "status" }, tone: { $: "tone" } },
			{ type: "text", content: { $: "flag" }, size: "caption" },
		],
	},
});

it("resolves a widget's state manifest into a source, and lists it without HTML or raw state", async () => {
	const session = await makeSession("sources-budget");
	const widget = await makeWidget(session, "Budget widget");
	const revision = await setState(session, widget, {
		pim: { manifest: budgetManifest() },
		summary: { spent: 420, delta: "-8%", left: 180.5, status: "On track", tone: "success", flag: true, secret: "never sent" },
	});

	// The catalog and the per-widget route answer the same resolved source.
	const listed = await ask(token, "GET", "widgets/sources");
	assert.equal(listed.status, 200, JSON.stringify([listed.json, t.errors]));
	const source = listed.json.sources.find((entry: { id: string }) => entry.id === widget);
	assert.ok(source, "the manifest widget is in the catalog");
	assert.equal(source.session, session);
	assert.equal(typeof source.sessionName, "string");
	assert.ok(source.sessionName.length > 0);
	assert.equal(source.name, "Budget widget");
	assert.equal(source.title, "Budget", "title is trimmed");
	assert.deepEqual(source.families, ["small", "medium"]);
	assert.equal(source.mode, "snapshot", "snapshot mode is the default for an HTML widget");
	assert.equal(source.version, 1);
	assert.equal(source.revision, revision);
	assert.equal(typeof source.updatedAt, "number");
	// The bindings are resolved: numbers become short text in string fields, booleans true/false, missing fields drop.
	assert.deepEqual(source.spec, {
		title: "Budget",
		items: [
			{ type: "stat", label: "Spent", value: "420", delta: "-8%" },
			{ type: "stat", label: "Left", value: "180.5" },
			{ type: "badge", label: "On track", tone: "success" },
			{ type: "text", content: "true", size: "caption" },
		],
	});
	// No HTML, no raw state, no token anywhere in the answer.
	const wire = JSON.stringify(listed.json);
	assert.ok(!wire.includes("<script"), "no HTML in the catalog");
	assert.ok(!wire.includes("secret-html"), "no widget HTML in the catalog");
	assert.ok(!wire.includes("never sent"), "only bound values reach the phone, not the rest of the state");
	assert.ok(!wire.includes(token), "no bearer token in the catalog");

	const one = await ask(token, "GET", `sessions/${session}/widgets/${widget}/source`);
	assert.equal(one.status, 200, JSON.stringify([one.json, t.errors]));
	assert.equal(typeof one.json.source.updatedAt, "number");
	assert.deepEqual({ ...one.json.source, updatedAt: 0 }, { ...source, updatedAt: 0 });

	// The session's widget row now carries the manifest's title and families.
	const rows = await ask(token, "GET", `sessions/${session}/widgets`);
	assert.equal(rows.status, 200, JSON.stringify([rows.json, t.errors]));
	assert.deepEqual(rows.json.widgets, [
		{ id: widget, name: "Budget widget", version: 1, errors: 0, eligible: true, title: "Budget", families: ["small", "medium"] },
	]);

	// A later state change moves the revision, and a binding that now resolves to a new value follows.
	await setState(session, widget, { summary: { spent: 500 } });
	const later = await ask(token, "GET", `sessions/${session}/widgets/${widget}/source`);
	assert.equal(later.status, 200, JSON.stringify([later.json, t.errors]));
	assert.equal(later.json.source.revision, revision + 1);
	assert.ok(JSON.stringify(later.json.source.spec).includes('"value":"500"'));
});

it("resolves a v2 manifest: gradient background, per-family views, ring/bar numbers and a spark series", async () => {
	const session = await makeSession("sources-v2");
	const widget = await makeWidget(session, "Seri widget");
	await setState(session, widget, {
		pim: {
			manifest: {
				schema: 1,
				title: "Seri",
				families: ["small", "medium"],
				state: "summary",
				// The v2 widget spec nested in the manifest's view: container background, gradient, fallback items and
				// per-family views.
				view: {
					containerBackground: true,
					background: {
						type: "gradient",
						angle: 90,
						stops: [
							{ color: { $: "from" }, location: 0 },
							{ color: "#0f172a", location: 1 },
						],
					},
					items: [{ type: "text", content: { $: "note" } }],
					views: {
						small: {
							items: [
								{ type: "ring", value: { $: "count" }, total: { $: "goal" }, label: { $: "name" }, tone: "accent" },
							],
						},
						medium: {
							items: [
								{ type: "bar", value: { $: "count" }, total: { $: "goal" }, label: "Used" },
								// Per-index bindings: strings and numbers both become numbers.
								{ type: "spark", values: [{ $: "d0" }, { $: "d1" }, { $: "d2" }], label: "Week" },
								// A whole numeric series bound at once.
								{ type: "spark", values: { $: "series" }, label: "All", tone: "success" },
							],
						},
					},
				},
			},
		},
		summary: {
			from: "#1d4ed8",
			note: "Seri",
			count: "3",
			goal: 7,
			name: "Seri",
			d0: "1",
			d1: 4,
			d2: "2",
			series: [1, 2, 3, 4, 5, 6, 7],
		},
	});
	const one = await ask(token, "GET", `sessions/${session}/widgets/${widget}/source`);
	assert.equal(one.status, 200, JSON.stringify([one.json, t.errors]));
	assert.deepEqual(one.json.source.spec, {
		containerBackground: true,
		background: {
			type: "gradient",
			angle: 90,
			stops: [
				{ color: "#1d4ed8", location: 0 },
				{ color: "#0f172a", location: 1 },
			],
		},
		items: [{ type: "text", content: "Seri" }],
		views: {
			small: { items: [{ type: "ring", value: 3, total: 7, label: "Seri", tone: "accent" }] },
			medium: {
				items: [
					{ type: "bar", value: 3, total: 7, label: "Used" },
					{ type: "spark", values: [1, 4, 2], label: "Week" },
					{ type: "spark", values: [1, 2, 3, 4, 5, 6, 7], label: "All", tone: "success" },
				],
			},
		},
	});

	// The compatibility form: v2 fields at the manifest's top level merge into the resolved spec, and what the view
	// itself sets wins.
	const top = await makeWidget(session, "Top-level v2");
	await setState(session, top, {
		pim: {
			manifest: {
				schema: 1,
				title: "Top",
				families: ["large"],
				background: "#123456",
				containerBackground: true,
				views: { large: { items: [{ type: "ring", percent: { $: "pct" }, label: "Done" }] } },
				view: { items: [{ type: "bar", value: { $: "used" }, total: 10, label: "Used" }] },
			},
		},
		used: 4,
		pct: 40,
	});
	const topSource = await ask(token, "GET", `sessions/${session}/widgets/${top}/source`);
	assert.equal(topSource.status, 200, JSON.stringify([topSource.json, t.errors]));
	assert.deepEqual(topSource.json.source.spec, {
		background: "#123456",
		containerBackground: true,
		views: { large: { items: [{ type: "ring", percent: 40, label: "Done" }] } },
		items: [{ type: "bar", value: 4, total: 10, label: "Used" }],
	});
});

it("lets a manifest opt out of the snapshot pipeline with mode: native", async () => {
	const session = await makeSession("sources-mode");
	const widget = await makeWidget(session, "Native widget");
	await setState(session, widget, {
		pim: { manifest: { ...budgetManifest(), mode: "native" } },
		summary: { spent: 10, delta: "+1%", left: 20, status: "Ok", tone: "success", flag: false },
	});
	const one = await ask(token, "GET", `sessions/${session}/widgets/${widget}/source`);
	assert.equal(one.status, 200, JSON.stringify([one.json, t.errors]));
	assert.equal(one.json.source.mode, "native", "the manifest's mode reaches the app");
	// The resolved Genui spec is still carried: it is the fallback (and the native drawing).
	assert.ok(Array.isArray(one.json.source.spec.items));
	const listed = await ask(token, "GET", "widgets/sources");
	const found = listed.json.sources.find((source: { id: string }) => source.id === widget);
	assert.equal(found?.mode, "native", "the catalog carries the mode too");
});

it("keeps invalid, oversized and empty manifests out of the catalog", async () => {
	const session = await makeSession("sources-invalid");
	const cases: [string, Record<string, unknown>][] = [
		["No manifest", { summary: { spent: 1 } }],
		["Bad schema", { pim: { manifest: { ...budgetManifest(), schema: 2 } } }],
		["No title", { pim: { manifest: { ...budgetManifest(), title: "   " } } }],
		["Long title", { pim: { manifest: { ...budgetManifest(), title: "x".repeat(81) } } }],
		["Bad family", { pim: { manifest: { ...budgetManifest(), families: ["huge"] } } }],
		["Bad state path", { pim: { manifest: { ...budgetManifest(), state: "a..b" } } }],
		["Huge view", { pim: { manifest: { ...budgetManifest(), view: { items: [{ type: "text", content: "x".repeat(40_000) }] } } } }],
		["Deep view", { pim: { manifest: { ...budgetManifest(), view: deepView(14) } } }],
		["Zero nodes", { pim: { manifest: { ...budgetManifest(), view: { items: [{ $: "rows" }] } } }, rows: [{ a: 1 }] }],
		["Huge output", { pim: { manifest: { ...budgetManifest(), view: { items: [{ type: "text", content: { $: "big" } }] } } }, summary: { big: "y".repeat(70_000) } }],
		["Bad background", { pim: { manifest: { ...budgetManifest(), background: 5 } } }],
		["Bad views", { pim: { manifest: { ...budgetManifest(), views: [] } } }],
		["Bad containerBackground", { pim: { manifest: { ...budgetManifest(), containerBackground: "yes" } } }],
		["Bad mode", { pim: { manifest: { ...budgetManifest(), mode: "web" } } }],
		["Non-string mode", { pim: { manifest: { ...budgetManifest(), mode: 1 } } }],
	];
	const widgets: string[] = [];
	for (const [label, state] of cases) {
		const widget = await makeWidget(session, label);
		widgets.push(widget);
		await setState(session, widget, state);
	}
	const listed = await ask(token, "GET", "widgets/sources");
	assert.equal(listed.status, 200, JSON.stringify([listed.json, t.errors]));
	const returned = new Set(listed.json.sources.map((source: { id: string }) => source.id));
	for (const [index, widget] of widgets.entries()) assert.ok(!returned.has(widget), `ineligible widget ${cases[index][0]} is not a source`);
	// The session's own list marks each one ineligible, with no manifest title to show.
	const rows = await ask(token, "GET", `sessions/${session}/widgets`);
	for (const row of rows.json.widgets) {
		assert.equal(row.eligible, false, row.name);
		assert.equal(row.title, undefined, row.name);
		assert.equal(row.families, undefined, row.name);
	}
	// The per-widget source route answers null for a living but ineligible widget.
	const one = await ask(token, "GET", `sessions/${session}/widgets/${widgets[0]}/source`);
	assert.equal(one.status, 200, JSON.stringify([one.json, t.errors]));
	assert.deepEqual(one.json, { source: null });
});

it("filters the catalog by ids and session, omits archived sessions, and refuses strangers", async () => {
	const first = await makeSession("sources-one");
	const second = await makeSession("sources-two");
	const a = await makeWidget(first, "A");
	const b = await makeWidget(second, "B");
	await setState(first, a, {
		pim: { manifest: { schema: 1, title: "Direct manifest", families: ["large"], view: [{ type: "text", content: "Hello" }] } },
	});
	// Plan B's other spelling: the manifest itself under state.pim.
	await setState(second, b, {
		pim: { schema: 1, title: "B", view: { items: [{ type: "text", content: { $: "message" } }] } },
		message: "Hi",
	});

	const all = await ask(token, "GET", "widgets/sources");
	assert.equal(all.status, 200, JSON.stringify([all.json, t.errors]));
	const foundA = all.json.sources.find((source: { id: string }) => source.id === a);
	const foundB = all.json.sources.find((source: { id: string }) => source.id === b);
	assert.equal(foundA?.title, "Direct manifest");
	assert.deepEqual(foundA?.families, ["large"]);
	assert.deepEqual(foundA?.spec, [{ type: "text", content: "Hello" }]);
	assert.equal(foundB?.title, "B");
	assert.equal(foundB?.families.includes("small") && foundB?.families.includes("medium"), true);

	// ?ids= only returns the requested eligible ids (and at most 30 ids are accepted).
	const onlyA = await ask(token, "GET", `widgets/sources?ids=${a},nope`);
	assert.equal(onlyA.status, 200, JSON.stringify([onlyA.json, t.errors]));
	assert.deepEqual(onlyA.json.sources.map((source: { id: string }) => source.id), [a]);
	assert.deepEqual((await ask(token, "GET", "widgets/sources?ids=")).json.sources, []);
	const tooMany = Array.from({ length: 31 }, (_, i) => `id${i}`).join(",");
	assert.equal((await ask(token, "GET", `widgets/sources?ids=${tooMany}`)).status, 400);
	assert.equal((await ask(token, "GET", "widgets/sources?ids=../x")).status, 400);

	// ?session= only that session's sources.
	const onlyFirst = await ask(token, "GET", `widgets/sources?session=${first}`);
	assert.equal(onlyFirst.status, 200, JSON.stringify([onlyFirst.json, t.errors]));
	assert.deepEqual(onlyFirst.json.sources.map((source: { id: string }) => source.id), [a]);

	// An archived session's widgets leave the catalog.
	const archived = await ask(token, "POST", `sessions/${second}/archive`, {});
	assert.equal(archived.status, 200, JSON.stringify([archived.json, t.errors]));
	const afterArchive = await ask(token, "GET", "widgets/sources");
	assert.equal(afterArchive.status, 200, JSON.stringify([afterArchive.json, t.errors]));
	assert.ok(!afterArchive.json.sources.some((source: { id: string }) => source.id === b));

	// Another person sees none of it; the source route is refused for them; nobody is refused without a sign-in.
	const stranger = t.token(await person(t, { name: "Outsider" }, context));
	const strangerCatalog = await ask(stranger, "GET", "widgets/sources");
	assert.equal(strangerCatalog.status, 200, JSON.stringify([strangerCatalog.json, t.errors]));
	assert.ok(!strangerCatalog.json.sources.some((source: { id: string }) => source.id === a || source.id === b));
	assert.equal((await ask(stranger, "GET", `sessions/${first}/widgets/${a}/source`)).status, 403);
	assert.equal((await ask(undefined, "GET", "widgets/sources")).status, 401);
	assert.equal((await ask(undefined, "GET", `sessions/${first}/widgets/${a}/source`)).status, 401);

	// A widget above the session (not living in it) is not a source of it.
	const above = await as(owner, async (ctx) => {
		const sessionRef = await ctx.get(Workspace, { workspace: first as WorkspaceId });
		const ref = await ctx.get(Workspace, { workspace: sessionRef.info.value.parent! });
		const out = await withTicks(ref, "make")!.makeThing({ kind: WidgetKind.name, name: "Above", input: { html: HTML } }, ctx);
		return out.thing;
	});
	assert.equal((await ask(token, "GET", `sessions/${first}/widgets/${above}/source`)).status, 403);
});

function deepView(depth: number): unknown {
	let node: unknown = { type: "text", content: "x" };
	for (let i = 0; i < depth; i++) node = { type: "col", items: [node] };
	return { items: [node] };
}

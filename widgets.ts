// The HTML widgets a session holds: what lives there (its name, newest version, the errors an open frame reported) and
// the one-time addresses a version runs at. The address is the widgets plugin's own frame route (`/x/pi.html-widgets/
// frame/…`): the app loads it in a web view of its own, under the sandbox and content policy that route serves, never
// the widget's HTML in Pi's page (`pi.html-widgets`'s README, "Rules": HTML in the Pi's page would run with the
// person's sign-in).
//
// A widget's frame talks to the page that shows it (`pi.html-widgets`'s bridge: `pi.send`, `pi.state`,
// `pi.presence`), and in a web view of its own the frame's parent would be itself. So the app loads a host page of
// ours instead (`widgetHost`): a small signed page whose only content is the frame in an iframe and a script that
// relays the bridge's messages to the app (`window.webkit.messageHandlers.piWidget`) and the app's answers back.
// Everything privileged stays in the app's own requests to the routes below, as the person signed in: the page holds
// no bearer token and the frame's one-time token opens the frame and nothing else.

import {
	checkValue,
	type Ctx,
	forbidden,
	invalid,
	isChordError,
	type PiRoamPrincipal,
	reportError,
	ThingsList,
	until,
	WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { SendArgs, StateOps, WidgetId, WidgetKind } from "@earendil-works/pi-roam/v1/html-widgets";
import type { HttpRequest, HttpResponse } from "@earendil-works/pi-roam/v1/server";
import { SignIns } from "@earendil-works/pi-roam/v1/server/sign-in";
import { iosPlugin } from "./plugin.ts";
import { manifestOf, resolveManifest } from "./sources.ts";
import { STATE_SCRIPT } from "./widget-state-bridge.ts";

type Caller = Ctx<PiRoamPrincipal>;

/**
 * A widget as the app lists it: what it is called, its newest version, how many errors that version reported, and
 * whether it is an iOS Home Screen source (its state carries a valid manifest with a resolved view: `eligible`,
 * with the manifest's `title` and `families`). An ineligible widget has `eligible: false` and neither title nor
 * families.
 */
export type WidgetRow = {
	readonly id: string;
	readonly name: string;
	readonly version: number;
	readonly errors: number;
	readonly eligible: boolean;
	readonly title?: string;
	readonly families?: string[];
};

/** The widgets living in session `session`, as the person may read them: those there, not ones coming down from above. */
export async function widgetsOf(session: string, ctx: Caller): Promise<{ widgets: WidgetRow[] }> {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: WidgetKind.name, from: "here" });
	const { rows } = await until(things.list, () => true, ctx);
	const widgets = await Promise.all(rows.map((row) => widgetRow(session, row.thing, row.name, ctx)));
	return { widgets: widgets.filter((row) => row !== undefined) };
}

async function widgetRow(session: string, thing: string, name: string, ctx: Caller): Promise<WidgetRow | undefined> {
	try {
		const ref = withTicks(await ctx.get(WidgetKind.contract, { workspace: session as WorkspaceId, thing: thing as WidgetId }), "read");
		if (ref === undefined) return undefined;
		const newest = ref.newest.value;
		const reported = ref.errors.value;
		const state = ref.widgetState.value;
		const manifest = manifestOf(state.value);
		const spec = manifest === undefined ? undefined : resolveManifest(manifest, state.value);
		return {
			id: thing,
			name,
			version: newest.version,
			// The plugin keeps errors for the newest version only; one older row is never this version's.
			errors: reported.version === newest.version ? reported.errors.length : 0,
			eligible: spec !== undefined,
			...(spec !== undefined && manifest !== undefined ? { title: manifest.title, families: [...manifest.families] } : {}),
		};
	} catch (error) {
		// Deleted or closed to the person since the list was read: not there, and no reason to show none of the others.
		if (!isChordError(error, "forbidden")) reportError(`ios: the widget ${thing} of ${session} could not be read`, error, ctx);
		return undefined;
	}
}

/**
 * The widget object of `widget` in `session` as the person asking may read it: only a widget living in the session
 * (the same ones `widgetsOf` lists), with the Read tick's methods. Refused otherwise, as the widgets plugin refuses it.
 */
async function livingWidget(session: string, widget: string, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: WidgetKind.name, from: "here" });
	const { rows } = await until(things.list, () => true, ctx);
	if (!rows.some((row) => row.thing === widget)) throw forbidden("ios: you may not read this widget");
	const ref = withTicks(await ctx.get(WidgetKind.contract, { workspace, thing: widget as WidgetId }), "read");
	if (ref === undefined) throw forbidden("ios: you may not read this widget");
	return ref;
}

/**
 * Version `version` (the newest when left out) of widget `widget` in session `session`: its number and the one-time
 * address of the widget route that serves it into its sandboxed frame, signed in as the person asking, with the
 * newest version and the errors it reported. Only a widget living in the session: the same ones `widgetsOf` lists.
 */
export async function widgetFrame(session: string, widget: string, version: number | undefined, ctx: Caller) {
	const ref = await livingWidget(session, widget, ctx);
	const frame = await ref.frame(version === undefined ? {} : { version }, ctx);
	const newest = ref.newest.value;
	const reported = ref.errors.value;
	return {
		version: frame.version,
		url: frame.url,
		// The newest version and its errors, from the same read: a card needs no second request for the session's list.
		newestVersion: newest.version,
		errors: reported.version === newest.version ? reported.errors.length : 0,
	};
}

/**
 * Delivers the value a widget's frame sent (`pi.send`) to the agent of the session the widget lives in, as the person
 * asking: the widgets plugin's `send`, which only whoever may read the widget is granted.
 */
export async function widgetSend(
	session: string,
	widget: string,
	body: Readonly<Record<string, unknown>>,
	ctx: Caller,
): Promise<{}> {
	const ref = await livingWidget(session, widget, ctx);
	const args = { version: body.version, json: body.json, requestId: body.requestId };
	const problem = checkValue(SendArgs, args);
	if (problem !== undefined) throw invalid("args", `ios: the send: ${problem}`);
	// Checked against its schema just above.
	await ref.send(args as Parameters<typeof ref.send>[0], ctx);
	return {};
}

/** The widget's state and its revision as the person asking reads it (`widgetState`, on the Read tick). */
export async function widgetState(
	session: string,
	widget: string,
	ctx: Caller,
): Promise<{ value: unknown; revision: number }> {
	const ref = await livingWidget(session, widget, ctx);
	const state = ref.widgetState.value;
	return { value: state.value, revision: state.revision };
}

/**
 * Applies a frame's change (`pi.state.change`: Chord Delta's ops) to the widget's state, as the person asking
 * (`changeState`, on the Read tick): the revision that holds the change, or why it was refused.
 */
export async function widgetChange(
	session: string,
	widget: string,
	body: Readonly<Record<string, unknown>>,
	ctx: Caller,
): Promise<{ revision: number }> {
	const ref = await livingWidget(session, widget, ctx);
	const problem = checkValue(StateOps, body.ops);
	if (problem !== undefined) throw invalid("args", `ios: the state change: ${problem}`);
	// Checked against its schema just above.
	const changed = await ref.changeState({ ops: body.ops as unknown[] }, ctx);
	return { revision: changed.revision };
}

/** Where the host page of a widget version lives: below the plugin's route, its parts URI-encoded. */
export const WIDGET_HOST_PATH = iosPlugin.route("widget-host");

/** The path of `widget`'s version `version` in `session` on the host page route (the path a URL token is signed for). */
export function widgetHostPath(session: string, widget: string, version: number): string {
	return `${WIDGET_HOST_PATH}/${encodeURIComponent(session)}/${encodeURIComponent(widget)}/${version}`;
}

/**
 * A one-time signed address of the host page that shows version `version` (the newest when left out) of `widget` in
 * `session`, with the version it serves and the widget's newest version and errors. The address is signed for that
 * path alone, opens once and lasts a minute, as the frame address does; the host page asks the widgets plugin for a
 * fresh frame address itself.
 */
export async function widgetViewUrl(session: string, widget: string, version: number | undefined, ctx: Caller) {
	const ref = await livingWidget(session, widget, ctx);
	const principal = ctx.principal;
	if (principal?.kind !== "person" || principal.signIn === undefined) {
		throw forbidden("ios: opening a widget needs a person's sign-in");
	}
	// Validates the version (a version the widget doesn't have is refused as `frame` refuses it); the frame address
	// minted here is not used: the host page asks for its own when it opens.
	const frame = await ref.frame(version === undefined ? {} : { version }, ctx);
	const signIns = await ctx.get(SignIns, {});
	const path = widgetHostPath(session, widget, frame.version);
	const { url } = await signIns.urlToken({ signIn: principal.signIn, path, lasts: "once" }, ctx);
	const newest = ref.newest.value;
	const reported = ref.errors.value;
	return {
		url,
		widget,
		session,
		version: frame.version,
		newestVersion: newest.version,
		errors: reported.version === newest.version ? reported.errors.length : 0,
	};
}

/**
 * The host page on the server: a signed page (a URL token of the person's sign-in for this exact path, one use) that
 * shows a widget version in its sandboxed frame and relays the frame's bridge (`pi.send`, `pi.state`, `pi.presence`)
 * to the app's web view (`window.webkit.messageHandlers.piWidget`). No bearer token is in the page: the app makes
 * the privileged requests itself, as the person.
 */
export async function widgetHost(request: HttpRequest, ctx: Caller): Promise<HttpResponse> {
	try {
		if (ctx.principal?.kind !== "person") throw forbidden("ios: a person only");
		const session = request.params.session ?? "";
		const widget = request.params.widget ?? "";
		if (checkValue(WorkspaceId, session) !== undefined || checkValue(WidgetId, widget) !== undefined) {
			return { kind: "error", status: 400 };
		}
		const version = Number(request.params.version);
		if (!Number.isSafeInteger(version) || version < 1) return { kind: "error", status: 400 };
		const ref = await livingWidget(session, widget, ctx);
		const frame = await ref.frame({ version }, ctx);
		// The frame address the plugins plugin mints is a path on this Pi; anything else is not embedded in a page.
		if (!frame.url.startsWith("/") || frame.url.startsWith("//")) throw new Error("html-widgets: a frame address off this Pi");
		const nonce = request.nonce;
		const body = hostPage({ frame: frame.url, name: ctx.principal.name, person: ctx.principal.person, nonce });
		return {
			kind: "html",
			body,
			headers: {
				"Content-Security-Policy": hostPolicy(nonce),
				"Cache-Control": "no-store",
				"X-Content-Type-Options": "nosniff",
				"Referrer-Policy": "no-referrer",
			},
		};
	} catch (error) {
		if (!isChordError(error)) throw error;
		const status = error.code === "forbidden" ? 403 : error.code === "invalid" ? 400 : undefined;
		if (status === undefined) throw error;
		return { kind: "error", status };
	}
}

/**
 * The host page's content policy: nothing but the page's own two elements — its nonce-carrying script and style, and
 * the sandboxed frame from this Pi. It is never framed itself, and no form, base or connection leaves it.
 */
function hostPolicy(nonce: string): string {
	return [
		"default-src 'none'",
		`script-src 'nonce-${nonce}'`,
		`style-src 'nonce-${nonce}'`,
		"frame-src 'self'",
		"base-uri 'none'",
		"form-action 'none'",
		"frame-ancestors 'none'",
	].join("; ");
}

/** `text` safe inside a double-quoted HTML attribute or element text. */
function escaped(text: string): string {
	return text
		.replaceAll("&", "&amp;")
		.replaceAll('"', "&quot;")
		.replaceAll("<", "&lt;")
		.replaceAll(">", "&gt;");
}

/** `value` as JSON safe inside an inline script (a literal `<` would close the script element). */
function scriptJson(value: unknown): string {
	return JSON.stringify(value)
		.replaceAll("<", "\\u003c")
		.replaceAll("\u2028", "\\u2028")
		.replaceAll("\u2029", "\\u2029");
}

/** The host page: the frame in its iframe and the bridge script that talks to the app. */
function hostPage({ frame, name, person, nonce }: { frame: string; name: string; person: string; nonce: string }): string {
	// `#card`: the page sizes itself to the frame's content (the app measures it); otherwise it fills its view and the
	// frame scrolls its own page. The iframe has no src in the markup: the script sets it (a snapshot's `#snapshot`
	// fragment is only known client-side and must reach the widget's own document, not the server's one-time route).
	return `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<style nonce="${escaped(nonce)}">html,body{margin:0;padding:0;height:100%;background:#fff}iframe{display:block;width:100%;height:100%;border:0}html.card,html.card body{height:auto}html.card iframe{height:180px}</style>
</head><body>
<iframe id="w" title="Widget" referrerpolicy="no-referrer"></iframe>
<script nonce="${escaped(nonce)}">${hostBridge(name, person, frame)}</script>
</body></html>`;
}

/** The host page's script: the frame bridge's messages to the app, and the app's answers back into the frame. */
function hostBridge(name: string, person: string, frame: string): string {
	return HOST_BRIDGE.replace("__STATE_SCRIPT__", () => scriptJson(STATE_SCRIPT)).replace(
		"__CONFIG__",
		() => scriptJson({ name, person, frame }),
	);
}

/**
 * The host bridge, run in the window that holds the widget's frame. The frame's bridge (`frame.ts`) posts its
 * messages to it: `ready` (post `pi.state`'s module and the state, and who has the widget open), `send` (`pi.send`,
 * to the app's send route), `change` (`pi.state.change`'s ops, to the app's state route, then the state it holds),
 * `presence-set` (this viewer's live value, echoed back in the presence list). A request to the app carries an id of
 * its own; the app answers it with `piHost.settle(id, ok, payload)` (the JSON of the route's answer, or its error).
 * In card mode (`#card`) the frame's content height comes from the app's measuring script in the frame as a message to
 * this page, which sizes the iframe to it; the app then measures this page as it did a frame page before.
 */
const HOST_BRIDGE = `(() => {
	const CHANNEL = "pi.html-widgets";
	const HOST = "pim-host";
	const STATE_SCRIPT = __STATE_SCRIPT__;
	const CONFIG = __CONFIG__;
	const card = location.hash === "#card";
	if (card) document.documentElement.className = "card";
	let frame = null;
	const findFrame = () => { frame = document.getElementById("w"); };
	// The frame's address carries the host page's #snapshot fragment (a fragment is client-side only and never
	// reaches the signed one-time route): the widget's HTML switches to its full-bleed stylesheet when it sees it.
	// Card/full are the host page's own hints and stay off the frame address.
	const startFrame = () => {
		findFrame();
		if (!frame) return;
		const fragment = location.hash === "#snapshot" ? "#snapshot" : "";
		try { frame.src = CONFIG.frame + fragment; } catch {}
	};
	startFrame();
	const post = (message) => {
		try { if (!frame) findFrame(); if (frame && frame.contentWindow) frame.contentWindow.postMessage(message, "*"); } catch {}
	};
	const native = (message) => {
		try { window.webkit.messageHandlers.piWidget.postMessage(message); } catch {}
	};
	const errorOf = (payload) => {
		if (payload && typeof payload === "object" && typeof payload.error === "string" && payload.error !== "") return payload.error;
		return "The widget's request was refused.";
	};
	let me = { frame: "pim", name: CONFIG.name, person: CONFIG.person, me: true, since: Date.now(), visible: true, value: null };
	const postPresence = () => post({ channel: CHANNEL, kind: "presence", people: [me] });
	const pending = new Map();
	let seq = 0;
	const ask = (kind, fields) => new Promise((resolve) => {
		seq += 1;
		const request = "r" + seq + "-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 8);
		pending.set(request, resolve);
		native(Object.assign({ kind: kind, request: request }, fields));
	});
	window.piHost = {
		settle: function (request, ok, payload) {
			if (typeof request !== "string") return;
			const resolve = pending.get(request);
			if (!resolve) return;
			pending.delete(request);
			resolve({ ok: ok === true, payload: payload });
		},
	};
	const postState = (state) => {
		if (!state || typeof state !== "object") return;
		if (!state.value || typeof state.value !== "object" || Array.isArray(state.value)) return;
		if (typeof state.revision !== "number") return;
		post({ channel: CHANNEL, kind: "state", value: state.value, revision: state.revision });
	};
	const refreshState = () => {
		void ask("state", {}).then((result) => { if (result.ok) postState(result.payload); });
	};
	const deliver = (id, json) => {
		void ask("send", { id: id, json: json }).then((result) => {
			if (result.ok) post({ channel: CHANNEL, kind: "sent", id: id, ok: true });
			else post({ channel: CHANNEL, kind: "sent", id: id, ok: false, error: errorOf(result.payload) });
		});
	};
	const change = (id, ops) => {
		void ask("change", { ops: ops }).then((result) => {
			if (result.ok && result.payload && typeof result.payload.revision === "number") {
				post({ channel: CHANNEL, kind: "changed", id: id, ok: true, revision: result.payload.revision });
				refreshState();
			} else {
				post({ channel: CHANNEL, kind: "changed", id: id, ok: false, error: errorOf(result.payload) });
			}
		});
	};
	let started = false;
	const fromFrame = (message) => {
		if (!message || typeof message !== "object" || message.channel !== CHANNEL) return;
		if (message.kind === "ready") {
			// The frame's bridge says ready once per document; a page that repeats it does not get another state ask.
			if (started) return;
			started = true;
			post({ channel: CHANNEL, kind: "state-module", code: STATE_SCRIPT });
			postPresence();
			refreshState();
			return;
		}
		if (message.kind === "send") {
			if (typeof message.id !== "string" || message.id.length === 0 || message.id.length > 64) return;
			if (typeof message.json !== "string" || message.json.length === 0 || message.json.length > 65536) return;
			deliver(message.id, message.json);
			return;
		}
		if (message.kind === "change") {
			if (typeof message.id !== "string" || message.id.length === 0 || message.id.length > 64) return;
			if (!Array.isArray(message.ops) || message.ops.length === 0 || message.ops.length > 4096) return;
			change(message.id, message.ops);
			return;
		}
		if (message.kind === "presence-set") {
			if (typeof message.json !== "string" || message.json.length === 0 || message.json.length > 4096) return;
			try {
				me = Object.assign({}, me, { value: JSON.parse(message.json) });
				postPresence();
			} catch {}
			return;
		}
	};
	addEventListener("message", (event) => {
		if (!frame) findFrame();
		if (!frame || event.source !== frame.contentWindow) return;
		const data = event.data;
		if (!data || typeof data !== "object") return;
		if (data.channel === HOST && data.kind === "height") {
			const height = Number(data.height);
			if (card && Number.isFinite(height) && height >= 0) {
				frame.style.height = Math.min(20000, Math.max(0, Math.ceil(height))) + "px";
			}
			return;
		}
		fromFrame(data);
	});
})();`;

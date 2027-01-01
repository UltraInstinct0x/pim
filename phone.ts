// Pim on a phone's home screen: a small page of its own (`/x/khosla.ios/phone`) with Pim's name and icon. In a browser it
// says how to put it there; opened from the home screen it goes to Pim, or, the first time (an app on the home screen
// shares no sign-in with the browser), signs in with the link the browser copied. Its service worker keeps the page, so
// Pim starts without waiting for the Mac, and shows the alerts (`alerts.ts`).

import { readFile } from "node:fs/promises";
import { type Ctx, contribute, type FacetHost, type PiRoamPrincipal, SIGN_IN_STORAGE } from "@earendil-works/pi-roam/v1";
import { pluginFile } from "@earendil-works/chord/plugins";
import { Http, type HttpResponse } from "@earendil-works/pi-roam/v1/server";
import { MySignIns } from "@earendil-works/pi-roam/v1/sign-in";
import { PimApp } from "./contract.ts";
import { iosPlugin } from "./plugin.ts";

const PAGE = iosPlugin.route("phone");
const PIM = `/?app=${PimApp}`;

/** Beside the page, not below it: a worker reaches only what is at or below its own folder. */
export const WORKER_AT = iosPlugin.route("phone-worker.js");

const MANIFEST = {
	name: "Pim",
	short_name: "Pim",
	description: "Pi Roam in your pocket. Unofficial.",
	id: PAGE,
	start_url: PAGE,
	scope: "/",
	display: "standalone",
	background_color: "#1b1b1b",
	theme_color: "#1b1b1b",
	icons: [{ src: `${PAGE}/icon.png`, sizes: "512x512", type: "image/png", purpose: "any" }],
};

/** Serves the page, its manifest, icon and worker to anyone (they hold nothing), and the link to the person signed in. */
export function servePhone(host: FacetHost<PiRoamPrincipal>): void {
	contribute(host, iosPlugin.id("phone"), (self) => {
		const open = (handler: () => Promise<HttpResponse> | HttpResponse) => ({ public: true, page: true, handler: async () => handler() }) as const;
		self.contribute(Http, {
			routes: {
				[`GET ${PAGE}`]: {
					public: true,
					page: true,
					handler: async (request) => ({
						kind: "html",
						body: page(request.nonce),
						headers: { "Content-Security-Policy": policy(request.nonce), "Cache-Control": "no-cache" },
					}),
				},
				[`GET ${PAGE}/manifest.webmanifest`]: open(() => text("application/manifest+json", JSON.stringify(MANIFEST))),
				[`GET ${WORKER_AT}`]: open(() => text("text/javascript; charset=utf-8", WORKER)),
				[`GET ${PAGE}/icon.png`]: open(async () => bytes("image/png", await readFile(pluginFile("./icon.png")))),
				[`POST ${PAGE}/link`]: async (request, context) => {
					// Cast: Chord types a route's principal as any app's; the server authenticated a Pi Roam one.
					const ctx = context as Ctx<PiRoamPrincipal>;
					if (ctx.principal?.kind !== "person") return { kind: "error", status: 403 };
					let body: unknown;
					try {
						body = await request.json();
					} catch {
						return { kind: "error", status: 400 };
					}
					const { origin } = (body ?? {}) as { origin?: unknown };
					if (typeof origin !== "string") return { kind: "error", status: 400 };
					const { url } = await (await ctx.get(MySignIns, {})).linkDevice({ origin }, ctx);
					return { kind: "json", value: { url }, headers: { "Cache-Control": "no-store" } };
				},
			},
		});
	});
}

function text(mime: string, body: string): HttpResponse {
	return bytes(mime, Buffer.from(body));
}

function bytes(mime: string, body: Buffer): HttpResponse {
	const read = async (offset: number, length: number) => body.subarray(offset, offset + length);
	return { kind: "bytes", mime, size: body.length, inline: true, read, headers: { "Cache-Control": "no-cache" } };
}

function policy(nonce: string): string {
	return [
		"default-src 'none'",
		`script-src 'nonce-${nonce}'`,
		`style-src 'self' 'nonce-${nonce}'`,
		"font-src 'self'",
		"img-src 'self'",
		"connect-src 'self'",
		"manifest-src 'self'",
		"worker-src 'self'",
		"base-uri 'none'",
		"form-action 'none'",
		"frame-ancestors 'none'",
	].join("; ");
}

/** Keeps this one page (never anything of the person's): the kept one at once, a newer one for the next start. */
const WORKER = `
const KEPT = "pim-phone-1";
self.addEventListener("install", (event) => event.waitUntil(caches.open(KEPT).then((it) => it.add("${PAGE}")).then(() => self.skipWaiting())));
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));
self.addEventListener("fetch", (event) => {
	const { request } = event;
	if (request.mode !== "navigate" || new URL(request.url).pathname !== "${PAGE}") return;
	event.respondWith(caches.open(KEPT).then(async (it) => {
		const fresh = fetch(request).then((answer) => { if (answer.ok) it.put("${PAGE}", answer.clone()); return answer; });
		event.waitUntil(fresh.catch(() => undefined));
		return (await it.match("${PAGE}")) ?? fresh;
	}));
});
const safeOpen = (value) => typeof value === "string" && value.startsWith("/") && !value.startsWith("//") && !value.startsWith("/\\\\") && !/[\\x00-\\x1f\\x7f]/.test(value) && new URL(value, self.location.origin).origin === self.location.origin ? value : "${PIM}";
self.addEventListener("push", (event) => {
	let data;
	try { data = event.data ? event.data.json() : null; } catch { return; }
	if (data === null || typeof data !== "object") return;
	const { title = "Pim", body = "", tag, count = 0 } = data;
	const open = safeOpen(data.open);
	const shown = self.registration.showNotification(typeof title === "string" ? title : "Pim", { body: typeof body === "string" ? body : "", tag: typeof tag === "string" ? tag : undefined, icon: "${PAGE}/icon.png", data: { open } });
	event.waitUntil(Promise.all([shown, typeof count === "number" && count > 0 ? self.navigator.setAppBadge?.(count) : undefined]));
});
self.addEventListener("notificationclick", (event) => {
	event.notification.close();
	const open = safeOpen(event.notification.data && event.notification.data.open);
	event.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(async ([page]) => {
		if (page === undefined) return self.clients.openWindow(open);
		await page.focus();
		page.postMessage({ pim: "open", open });
	}));
});
`;

function page(nonce: string): string {
	return `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="Pim">
<meta name="theme-color" media="(prefers-color-scheme: light)" content="#fcfcfc">
<meta name="theme-color" media="(prefers-color-scheme: dark)" content="#1b1b1b">
<title>Pim</title>
<link rel="manifest" href="${PAGE}/manifest.webmanifest">
<link rel="apple-touch-icon" href="${PAGE}/icon.png">
<link rel="stylesheet" href="/fonts/elanor/niphra-sans.css">
<link rel="stylesheet" href="/tokens.css">
<script nonce="${nonce}">
const standalone = navigator.standalone === true || matchMedia("(display-mode: standalone)").matches;
const signedIn = localStorage.getItem(${JSON.stringify(SIGN_IN_STORAGE)}) !== null;
if (standalone && signedIn) location.replace(${JSON.stringify(PIM)});
if ("serviceWorker" in navigator) navigator.serviceWorker.register("${WORKER_AT}", { scope: "${PAGE}" }).catch(() => {});
</script>
<style nonce="${nonce}">
body { margin: 0; min-height: 100dvh; display: grid; place-items: center; background: var(--semantic-color-background-canvas); color: var(--semantic-color-text-primary); font: 1.0625rem/1.45 var(--primitive-font-family-sans-serif, system-ui); }
main { box-sizing: border-box; width: min(100%, 25rem); padding: 2rem 1.5rem calc(2rem + env(safe-area-inset-bottom)); }
img { width: 72px; height: 72px; border-radius: 16px; }
h1 { margin: 1rem 0 .25rem; font-size: 1.625rem; line-height: 1.2; }
p { margin: 0 0 1.5rem; color: var(--semantic-color-text-secondary); }
ol { margin: 0; padding: 0; list-style: none; counter-reset: step; }
li { position: relative; margin-bottom: 1.25rem; padding-left: 2.5rem; counter-increment: step; }
li::before { content: counter(step); position: absolute; left: 0; width: 1.75rem; height: 1.75rem; border-radius: 50%; background: var(--semantic-color-background-fill-secondary); font-size: .875rem; line-height: 1.75rem; text-align: center; }
button, a.go { box-sizing: border-box; display: block; width: 100%; min-height: 3rem; margin-top: .625rem; padding: .75rem 1rem; border: 0; border-radius: .75rem; background: var(--semantic-color-background-fill-primary); color: var(--semantic-color-text-on-primary-fill); font: inherit; text-align: center; text-decoration: none; }
input { box-sizing: border-box; width: 100%; min-height: 3rem; margin-top: .625rem; padding: 0 .875rem; border: 1px solid var(--semantic-color-border-edge); border-radius: .75rem; background: none; color: inherit; font: inherit; }
#said { min-height: 1.5rem; margin-top: 1rem; }
[hidden] { display: none; }
</style>
<main>
<img src="${PAGE}/icon.png" alt="">
<h1>Pim</h1>
<div id="browser" hidden>
<p>Put it on your home screen and it opens like an app.</p>
<ol>
<li>Copy your sign-in. It works once, for 10 minutes.<button id="copy">Copy sign-in</button></li>
<li>In Safari tap Share, then <b>Add to Home Screen</b>. On Android: the browser’s menu, <b>Add to home screen</b>.</li>
<li>Open Pim from your home screen and tap <b>Paste sign-in</b>.</li>
</ol>
<a class="go" href="${PIM}">Just open it here</a>
</div>
<div id="first" hidden>
<p>Sign in once on this phone.</p>
<button id="paste">Paste sign-in</button>
<input id="link" type="url" placeholder="Or paste the link here" autocomplete="off" autocapitalize="off">
</div>
<div id="out" hidden><p>Sign in to Pi Roam in this browser first: on your Mac open Your settings, Sign-ins and security, Sign in another device. Then come back here.</p></div>
<p id="said" role="status"></p>
<p><small>Unofficial. Pi Roam is made by Earendil.</small></p>
</main>
<script nonce="${nonce}">
const at = (id) => document.getElementById(id);
const say = (words) => { at("said").textContent = words; };
at(standalone ? "first" : signedIn ? "browser" : "out").hidden = false;
at("copy").addEventListener("click", async () => {
	const headers = { "content-type": "application/json", authorization: "Bearer " + localStorage.getItem(${JSON.stringify(SIGN_IN_STORAGE)}) };
	const link = fetch("${PAGE}/link", { method: "POST", headers, body: JSON.stringify({ origin: location.origin }) })
		.then(async (answer) => { if (!answer.ok) throw new Error(); return (await answer.json()).url; });
	try {
		// Safari lets a copy wait for its text only when it is handed over like this, in the tap itself.
		await navigator.clipboard.write([new ClipboardItem({ "text/plain": link.then((url) => new Blob([url], { type: "text/plain" })) })]);
		say("Copied. Now add Pim to your home screen.");
	} catch { say("That didn’t work. Are you still signed in to Pi Roam here?"); }
});
const signIn = async (text) => {
	let link;
	try { link = new URL(text.trim()); } catch { return say("That isn’t a sign-in link."); }
	if (link.origin !== location.origin || !link.pathname.includes("/sign-in/") || link.hash.length < 2) return say("That isn’t a sign-in link for this Pi.");
	say("Signing in…");
	try {
		const answer = await fetch(link.pathname, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ token: link.hash.slice(1) }) });
		const { token } = answer.ok ? await answer.json() : {};
		if (!token) return say("This link was used or has expired. Copy a new one.");
		localStorage.setItem(${JSON.stringify(SIGN_IN_STORAGE)}, token);
		location.replace(${JSON.stringify(PIM)});
	} catch { say("Your Mac can’t be reached. Is it awake, and is Tailscale on?"); }
};
at("paste").addEventListener("click", async () => {
	try { await signIn(await navigator.clipboard.readText()); } catch { at("link").focus(); }
});
at("link").addEventListener("input", (event) => { if (event.target.value.includes("#")) void signIn(event.target.value); });
</script>
`;
}

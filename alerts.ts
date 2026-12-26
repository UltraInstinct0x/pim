// Alerts on a phone, also while Pim is closed: when something needs the person, a session answered or failed. Every
// person with a phone that asked for them is followed as themself, so an alert says only what they may read. What waits
// while the Mac or Pi is off is on Home when they open Pim; it is not told late.

import { setTimeout } from "node:timers/promises";
import {
	BACKGROUND_CONTEXT,
	type Ctx,
	contribute,
	type FacetHost,
	type Host,
	invalid,
	method,
	obj,
	PersonId,
	PI_WORKSPACE,
	type PiRoamPrincipal,
	query,
	reportError,
	RequestInbox,
	type SelectionRow,
	SelectionList,
	str,
	until,
	withAbortSignal,
} from "@earendil-works/pi-roam/v1";
import { ServerRuntime, serveSelections } from "@earendil-works/pi-roam/v1/server";
import { SignIns } from "@earendil-works/pi-roam/v1/server/sign-in";
import { ReadAt, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import { waiting } from "./board.ts";
import { PimApp } from "./contract.ts";
import { iosPlugin } from "./plugin.ts";
import { type Keys, makeKeys, seal, type Subscription, vapid } from "./push-crypto.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** A phone's subscription and the sign-in it belongs to: ending that sign-in ends its alerts. */
const Phones = iosPlugin.table("phones", {
	version: 1,
	columns: { endpoint: str(), person: PersonId, signIn: str(), p256dh: str(), auth: str() },
	key: ["endpoint"],
});

/** One row: the server's keys, which every phone's subscription is bound to. */
const KeysTable = iosPlugin.table("push-keys", {
	version: 1,
	columns: { id: str(), publicKey: str(), privateKey: str() },
	key: ["id"],
});

const Phone = obj({ endpoint: str(), person: PersonId, signIn: str(), p256dh: str(), auth: str() });

/** The phones and the keys, and who is followed; it checks no caller. */
export const Alerts = iosPlugin.local("alerts", {
	version: 1,
	params: {},
	members: {
		key: method(undefined, str()),
		put: method(Phone),
		/** Forgets phone `endpoint` of `person`. */
		remove: method(obj({ endpoint: str(), person: PersonId })),
		/** Sends `person`'s phones a first alert. */
		hello: method(obj({ endpoint: str(), person: PersonId })),
	},
});

/** The sessions a person sees, the last active first. */
const Recent = iosPlugin.selection("recent", {
	kinds: [SessionWorkspace],
	depth: "everything",
	sort: [{ by: "touchedAt", dir: "desc" }],
});

const HOME = `/?app=${PimApp}`;

/** Whom a push service may write to about these pushes, as VAPID asks. */
const SUBJECT = "https://github.com/gvkhosla/pim";

const PHONES_MAX = 1_000;
const SIGN_INS_MAX = 500;

/** How long an answer waits before it is told: by then someone looking at it has read it. */
const patience = () => Number(process.env.PIM_ALERT_DELAY_MS ?? 8_000);

/** How long after a failure the following of a person starts again. */
const AGAIN_MS = 30_000;

/** Browsers' own push services: a phone's page can name no other address for the server to call. */
const SERVICES = /(^|\.)(push\.apple\.com|googleapis\.com|push\.services\.mozilla\.com|notify\.windows\.com)$/;

/** Whether `endpoint` is a browser's push service. */
export function isPushService(endpoint: string): boolean {
	const url = URL.canParse(endpoint) ? new URL(endpoint) : undefined;
	if (process.env.PIM_ALERT_SERVICE !== undefined && url?.origin === process.env.PIM_ALERT_SERVICE) return true;
	return url?.protocol === "https:" && SERVICES.test(url.hostname);
}

/** What a phone shows, and what a tap opens. */
type Alert = { readonly title: string; readonly body: string; readonly tag: string; readonly open: string; readonly count: number };

/** Serves the phones on `host`, and follows everyone who has one. */
export function serveAlerts(host: FacetHost<PiRoamPrincipal>): void {
	serveSelections(host, [Recent]);
	host.serve(Alerts, (_params, self) => {
		const runtime = self.registry(ServerRuntime);
		const phones = self.table(Phones);
		const keysTable = self.table(KeysTable);
		const signIns = self.get(SignIns, {});
		/** Wakes the loop that decides who is followed. */
		let changed = () => {};

		const all = () =>
			self.tx(
				async (tx) =>
					(
						await tx.page(
							phones,
							query(Phones).orderBy((row) => row.endpoint, "asc"),
							PHONES_MAX,
						)
					).items,
				BACKGROUND_CONTEXT,
			);

		const keys = (): Promise<Keys> =>
			self.tx(async (tx) => {
				const made = (await tx.get(keysTable, { id: "keys" })) ?? { id: "keys", ...makeKeys() };
				tx.put(keysTable, made);
				return made;
			}, BACKGROUND_CONTEXT);

		const forget = (endpoint: string) =>
			self.tx(async (tx) => {
				tx.delete(phones, { endpoint });
			}, BACKGROUND_CONTEXT);

		/** Sends `alert` to `person`'s phones whose sign-in still stands (only `one`, if given). */
		const tell = async (person: PersonId, alert: Alert, one?: string) => {
			const { items } = await signIns.rows.ofPersonByLastUse.page({ person }, SIGN_INS_MAX, BACKGROUND_CONTEXT);
			const standing = new Set<string>(items.map(({ signIn }) => signIn));
			const own = await keys();
			for (const phone of await all()) {
				if (phone.person !== person || (one !== undefined && phone.endpoint !== one)) continue;
				if (!standing.has(phone.signIn)) await forget(phone.endpoint);
				else if (!(await push(phone, alert, own))) await forget(phone.endpoint);
			}
		};

		self.onLive(async (ctx) => {
			const ending = ctx.abortSignal ?? new AbortController().signal;
			const followed = new Map<PersonId, AbortController>();
			while (!ending.aborted) {
				const woken = new Promise<void>((done) => {
					changed = done;
					ending.addEventListener("abort", () => done(), { once: true });
				});
				const people = new Set((await all()).map(({ person }) => person));
				for (const [person, stop] of followed)
					if (!people.has(person)) {
						stop.abort();
						followed.delete(person);
					}
				for (const person of people) {
					if (followed.has(person)) continue;
					const stop = new AbortController();
					followed.set(person, stop);
					void keepFollowing(runtime.value.host, person, (alert) => tell(person, alert), AbortSignal.any([stop.signal, ending]));
				}
				await woken;
			}
		});

		return {
			key: async () => (await keys()).publicKey,
			put: async (phone) => {
				if (!isPushService(phone.endpoint)) throw invalid("args", "This browser’s push service isn’t known.");
				await self.tx(async (tx) => {
					tx.put(phones, phone);
				}, BACKGROUND_CONTEXT);
				changed();
				return null;
			},
			remove: async ({ endpoint, person }) => {
				if ((await all()).some((phone) => phone.endpoint === endpoint && phone.person === person)) await forget(endpoint);
				changed();
				return null;
			},
			hello: async ({ endpoint, person }) => {
				const words = { title: "Pim", body: "Alerts are on. You hear when Pi needs you or is done." };
				await tell(person, { ...words, tag: "hello", open: HOME, count: 0 }, endpoint);
				return null;
			},
		};
	});
	// Holds the alerts while the server runs: nothing else keeps them following.
	contribute(host, iosPlugin.id("alerting"), (self) => {
		self.get(Alerts, {});
	});
}

/** Follows `person` until `ending`, starting again after a failure. */
async function keepFollowing(
	host: Host<PiRoamPrincipal>,
	person: PersonId,
	tell: (alert: Alert) => Promise<void>,
	ending: AbortSignal,
): Promise<void> {
	while (!ending.aborted) {
		try {
			// As the person: what they may not see is not in what is read here.
			const principal = { kind: "person", person, name: "" } as const;
			await host.root((ctx) => Promise.all([followSessions(tell, ctx), followQuestions(tell, ctx)]), withAbortSignal(ending, BACKGROUND_CONTEXT), { principal });
		} catch (error) {
			if (ending.aborted) return;
			reportError("pim: a person's sessions are not followed for alerts; starting again", error);
			await setTimeout(AGAIN_MS, undefined, { signal: ending, ref: false }).catch(() => undefined);
		}
	}
}

/** Tells of each session that answered or failed since this began, once nobody read it for a moment. */
async function followSessions(tell: (alert: Alert) => Promise<void>, ctx: Caller): Promise<void> {
	const list = await ctx.get(SelectionList, { screen: iosPlugin.id("alerts"), selection: Recent.name, workspace: PI_WORKSPACE });
	const factsOf = (row: SelectionRow) => ({ answered: numberOf(row.summary?.answeredAt), failed: row.attention === "failed" });
	let before: ReadonlyMap<string, ReturnType<typeof factsOf>> | undefined;
	let last = "";
	const versionOf = (rows: readonly SelectionRow[]) => rows.map((row) => `${row.row} ${numberOf(row.summary?.answeredAt)} ${row.attention === "failed"}`).join();
	while (true) {
		const { rows } = await until(list.list, (now) => before === undefined || versionOf(now.rows) !== last, ctx);
		last = versionOf(rows);
		const now = new Map(rows.map((row) => [row.row as string, factsOf(row)]));
		for (const row of rows) {
			// Not in the list before: it was active before this began, or is new and has not answered yet.
			const was = before?.get(row.row) ?? (before === undefined ? now.get(row.row)! : { answered: 0, failed: false });
			const is = now.get(row.row)!;
			if (is.answered <= was.answered && (!is.failed || was.failed)) continue;
			void later(async () => {
				const current = list.list.value.rows.find((it) => it.row === row.row);
				if (current === undefined) return;
				const status = markOf(current);
				if (status !== "unread" && status !== "failed") return;
				const reason = current.summary?.reason;
				const body = status === "unread" ? "New answer" : typeof reason === "string" ? `Failed: ${reason}` : "Failed";
				await tell({ title: current.name, body, tag: row.row, open: `/-/session/${row.row}?app=${PimApp}`, count: 0 });
			}, ctx);
		}
		before = new Map([...(before ?? []), ...now]);
	}
}

/** Tells of each thing that starts to wait for the person, unless they answer it right away. */
async function followQuestions(tell: (alert: Alert) => Promise<void>, ctx: Caller): Promise<void> {
	const inbox = await ctx.get(RequestInbox, {});
	const known = new Set((await waiting(ctx)).map(({ id }) => id));
	let revision = inbox.revision.value;
	while (true) {
		revision = await until(inbox.revision, (now) => now !== revision, ctx);
		for (const { id } of await waiting(ctx)) {
			if (known.has(id)) continue;
			known.add(id);
			void later(async () => {
				const still = await waiting(ctx);
				const asked = still.find((it) => it.id === id);
				if (asked === undefined) return;
				const choices = asked.choices === null ? "" : `\n${asked.choices.join(" · ")}`;
				await tell({ title: `${asked.place} needs you`, body: `${asked.question}${choices}`, tag: id, open: HOME, count: still.length });
			}, ctx);
		}
	}
}

/** Runs `work` after a moment, unless the following ended meanwhile. */
async function later(work: () => Promise<void>, ctx: Caller): Promise<void> {
	try {
		await setTimeout(patience(), undefined, { ref: false, ...(ctx.abortSignal === undefined ? {} : { signal: ctx.abortSignal }) });
		await work();
	} catch (error) {
		if (ctx.abortSignal?.aborted !== true) reportError("pim: an alert was not sent", error);
	}
}

/** Sends `alert` to `phone`; `false`: its push service says it is gone for good. */
async function push(phone: Subscription, alert: Alert, keys: Keys): Promise<boolean> {
	// Cut to what one push may hold, its encryption included.
	const text = JSON.stringify({ ...alert, title: alert.title.slice(0, 120), body: alert.body.slice(0, 600) });
	const answer = await fetch(phone.endpoint, {
		method: "POST",
		headers: {
			Authorization: vapid(phone.endpoint, keys, SUBJECT, Math.floor(Date.now() / 1000) + 3600),
			"Content-Encoding": "aes128gcm",
			"Content-Type": "application/octet-stream",
			TTL: "43200",
			Urgency: "high",
		},
		body: new Uint8Array(seal(text, phone)),
		redirect: "error",
		signal: AbortSignal.timeout(20_000),
	});
	if (answer.status === 404 || answer.status === 410) return false;
	// The address is the phone's secret: never in a log.
	if (!answer.ok) reportError("pim: a push service refused an alert", `${answer.status} ${(await answer.text()).slice(0, 200)}`);
	return true;
}

function numberOf(value: unknown): number {
	return typeof value === "number" ? value : 0;
}

/** A session's status as Pi's lists show it. */
function markOf({ attention, summary, marks }: SelectionRow): "failed" | "unread" | "other" {
	if (attention === "failed") return "failed";
	const read = marks[ReadAt.name];
	return attention !== "working" && typeof read === "number" && read < numberOf(summary?.answeredAt) ? "unread" : "other";
}

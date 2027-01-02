// What the bots took on, as Pim's iOS routes serve it: the jobs howaboua.bots keeps, read and cancelled through the
// bots plugin's own public object (`JobsPage`), held as the signed-in person, so Pi's admission and the plugin's
// visibility decide what is listed and what may be cancelled, never this plugin.
//
// The declaration below is a copy of `JobsPage` in @howaboua/pi-roam-bots' `contract.ts` (the bots plugin is installed
// on the Pi, not a dependency of this repository). Chord binds remote contracts by name, version and fingerprint: when
// the bots plugin's declaration changes, this copy stays unbound (`contract_mismatch`) and the route reports the jobs
// as unavailable instead of guessing.

import {
	arr,
	bool,
	type Ctx,
	forbidden,
	int,
	invalid,
	isChordError,
	method,
	nul,
	nullable,
	obj,
	oneOf,
	type PiRoamPrincipal,
	plugin,
	type Reference,
	Server,
	SessionId,
	str,
	until,
	withAbortSignal,
} from "@earendil-works/pi-roam/v1";

const botsPlugin = plugin("howaboua.bots");

/**
 * How long a request waits for the bots plugin's object to bind before it is reported as unavailable. 1.5 s also
 * covers a cold activation (the first bind after Pi starts); binding is not retried past it.
 */
const READY_MS = 1_500;

/**
 * How long a bound request waits for the bots plugin's visibility to land. Its `JobsPage` starts with empty
 * `jobs`/`bots` and fills them asynchronously (`onLive` → `visibleTo` → `personMay`), and Chord's default linger is 0,
 * so every HTTP request holds a fresh object that answers empty at first. Bounded, together with the bind, by
 * `READY_MS`: the wait never runs past that ceiling.
 */
const SETTLE_MS = 800;

/** Bounds on what the route takes for a job's id: the bots plugin's own are short ids of letters, digits, `-` or `_`. */
const JOB_ID = /^[A-Za-z0-9_-]{1,64}$/;

const JobState = oneOf("working", "sleeping", "waiting", "done", "failed");

/** A bot's job, as the bots plugin describes it. */
const Job = obj({
	id: str(),
	bot: SessionId,
	title: str({ min: 1, max: 120 }),
	state: JobState,
	note: str({ max: 4_000 }),
	says: str({ max: 4_000 }),
	until: int(),
	from: nullable(SessionId),
	question: str(),
	request: str(),
	made: int(),
	at: int(),
	own: bool(),
	run: int(),
	idle: int(),
});

const Bot = obj({ session: SessionId, name: str(), about: str() });

/** howaboua.bots' `JobsPage`, version 1: every job of the bots the person may write to. */
export const JobsPage = botsPlugin.remote("jobs", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	admission: obj({}),
	state: { jobs: arr(Job), bots: arr(Bot), free: arr(SessionId) },
	methods: { cancel: method(obj({ id: str() }), nul()) },
});

/** A job as the app lists it: the plugin's fields, with the bot's name and whether its own idea is paused now. */
export type BotJobRow = {
	readonly id: string;
	readonly bot: string;
	/** The bot's name, omitted when the plugin did not list that bot so the app falls back to its own lookup. */
	readonly botName?: string;
	readonly title: string;
	readonly state: "working" | "sleeping" | "waiting" | "done" | "failed";
	readonly note: string;
	/** The result, the reason, the question or what it sleeps for. */
	readonly says: string;
	readonly until: number;
	readonly from: string | null;
	/** The Inbox request waiting for an answer, when one is. */
	readonly request: string;
	readonly own: boolean;
	/** Its own idea, while people use the project, so it does not go on yet. */
	readonly paused: boolean;
	readonly made: number;
	readonly updatedAt: number;
};

/** What `GET bots/jobs` answers: the jobs, the bots they belong to, and whether the bots plugin answered at all. */
export type BotJobList = {
	readonly available: boolean;
	readonly bots: { readonly session: string; readonly name: string; readonly about: string }[];
	readonly free: string[];
	readonly jobs: BotJobRow[];
};

type Caller = Ctx<PiRoamPrincipal>;

const UNAVAILABLE: BotJobList = { available: false, bots: [], free: [], jobs: [] };

/** Chord refusals that mean the bots plugin cannot answer: not installed/off, denied, or another contract. */
function absent(error: unknown): boolean {
	return (
		isChordError(error) &&
		(error.code === "unavailable" || error.code === "forbidden" || error.code === "contract_mismatch")
	);
}

/** Why the bots plugin cannot cancel, as the route's refusal; `undefined` when the error is not one of those. */
function refusal(error: unknown): Error | undefined {
	if (!isChordError(error)) return undefined;
	if (error.code === "unavailable")
		return forbidden("ios: the Bots plugin isn’t installed or running on this Pi");
	if (error.code === "contract_mismatch")
		return forbidden("ios: the Bots plugin on this Pi serves a different jobs contract than this app expects");
	if (error.code === "forbidden") return error;
	return undefined;
}

/** What tells a page's `jobs`/`bots` apart before and after the plugin's visibility lands. */
function pageKey(ref: Reference<typeof JobsPage>): string {
	return JSON.stringify([ref.jobs.value, ref.bots.value]);
}

/**
 * Lets a freshly bound `JobsPage` fill its visibility (`onLive` → `visibleTo` is async): a page that is already
 * populated is taken as is, an empty one waits for its `jobs`/`bots` to change, bounded by `SETTLE_MS` and the
 * request's `READY_MS` ceiling. If nothing lands in time, whatever the page holds then is used.
 */
async function settle(ref: Reference<typeof JobsPage>, ctx: Caller, started: number): Promise<void> {
	if (ref.jobs.value.length > 0 || ref.bots.value.length > 0) return;
	const budget = Math.min(SETTLE_MS, READY_MS - (Date.now() - started));
	if (budget <= 0) return;
	const before = pageKey(ref);
	const stop = new AbortController();
	const timer = setTimeout(() => stop.abort(), budget);
	try {
		const wait = withAbortSignal(stop.signal, ctx);
		await Promise.race([
			until(ref.jobs, () => pageKey(ref) !== before, wait),
			until(ref.bots, () => pageKey(ref) !== before, wait),
		]);
	} catch (error) {
		if (!stop.signal.aborted) throw error;
	} finally {
		clearTimeout(timer);
		stop.abort();
	}
}

/** The jobs of the bots the person may write to; `available: false` when the bots plugin isn't there to answer. */
export async function listBotJobs(ctx: Caller): Promise<BotJobList> {
	const started = Date.now();
	try {
		const ref = await ctx.get(JobsPage, {}, { readyTimeout: READY_MS });
		await settle(ref, ctx, started);
		const jobs = ref.jobs.value;
		const bots = ref.bots.value;
		const visible = new Set(bots.map((bot) => bot.session as string));
		// `free` comes from the plugin's whole store, not from what this person may see: keep only the listed bots.
		const free = ref.free.value.map((session) => session as string).filter((session) => visible.has(session));
		const names = new Map(bots.map((bot) => [bot.session as string, bot.name]));
		return {
			available: true,
			bots: bots.map((bot) => ({ session: bot.session as string, name: bot.name, about: bot.about })),
			free,
			jobs: jobs.map((job): BotJobRow => {
				const bot = job.bot as string;
				const name = names.get(bot);
				return {
					id: job.id,
					bot,
					...(name === undefined ? {} : { botName: name }),
					title: job.title,
					state: job.state,
					note: job.note,
					says: job.says,
					until: job.until,
					from: (job.from as string | null) ?? null,
					request: job.request,
					own: job.own,
					paused: job.own && job.state === "working" && !free.includes(bot),
					made: job.made,
					updatedAt: job.at,
				};
			}),
		};
	} catch (error) {
		if (absent(error)) return UNAVAILABLE;
		throw error;
	}
}

/** A job id from a route, checked before it reaches the bots plugin. */
export function jobIdOf(value: string): string {
	if (!JOB_ID.test(value)) throw invalid("args", "ios: no such job");
	return value;
}

/** Cancels job `id` through the bots plugin's `JobsPage.cancel`, which checks the person may write to its bot. */
export async function cancelBotJob(id: string, ctx: Caller): Promise<void> {
	const started = Date.now();
	let ref: Reference<typeof JobsPage>;
	try {
		ref = await ctx.get(JobsPage, {}, { readyTimeout: READY_MS });
		await settle(ref, ctx, started);
	} catch (error) {
		throw refusal(error) ?? error;
	}
	// The plugin's cancel checks `shown` (the async visibility); settling above is what lets a fresh page see the job.
	await ref.cancel({ id }, ctx);
}

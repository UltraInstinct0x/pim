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

/** How long a request waits for the bots plugin's object to bind before it is reported as unavailable. */
const READY_MS = 1_500;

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
	readonly botName: string;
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

/** The jobs of the bots the person may write to; `available: false` when the bots plugin isn't there to answer. */
export async function listBotJobs(ctx: Caller): Promise<BotJobList> {
	let ref: Reference<typeof JobsPage>;
	try {
		ref = await ctx.get(JobsPage, {}, { readyTimeout: READY_MS });
	} catch {
		return UNAVAILABLE;
	}
	// The member's first outcome: immediate on this host, and bounded like the hold itself.
	const wait = withAbortSignal(AbortSignal.timeout(READY_MS), ctx);
	try {
		const [jobs, bots, free] = await Promise.all([
			until(ref.jobs, (rows) => Array.isArray(rows), wait),
			until(ref.bots, (rows) => Array.isArray(rows), wait),
			until(ref.free, (rows) => Array.isArray(rows), wait),
		]);
		const names = new Map(bots.map((bot) => [bot.session as string, bot.name]));
		return {
			available: true,
			bots: bots.map((bot) => ({ session: bot.session as string, name: bot.name, about: bot.about })),
			free: free.map((session) => session as string),
			jobs: jobs.map((job) => ({
				id: job.id,
				bot: job.bot as string,
				botName: names.get(job.bot as string) ?? "",
				title: job.title,
				state: job.state,
				note: job.note,
				says: job.says,
				until: job.until,
				from: (job.from as string | null) ?? null,
				request: job.request,
				own: job.own,
				paused: job.own && job.state === "working" && !free.includes(job.bot),
				made: job.made,
				updatedAt: job.at,
			})),
		};
	} catch {
		return UNAVAILABLE;
	}
}

/** A job id from a route, checked before it reaches the bots plugin. */
export function jobIdOf(value: string): string {
	if (!JOB_ID.test(value)) throw invalid("args", "ios: no such job");
	return value;
}

/** Cancels job `id` through the bots plugin's `JobsPage.cancel`, which checks the person may write to its bot. */
export async function cancelBotJob(id: string, ctx: Caller): Promise<void> {
	let ref: Reference<typeof JobsPage>;
	try {
		ref = await ctx.get(JobsPage, {}, { readyTimeout: READY_MS });
	} catch {
		throw forbidden("ios: the Bots plugin isn’t installed or running on this Pi");
	}
	await ref.cancel({ id }, ctx);
}

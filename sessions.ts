// What the iOS app reads and does of a person's sessions, each as that person (`ctx.principal`).

import { createHash, randomUUID } from "node:crypto";
import { lstat, mkdir, rm } from "node:fs/promises";
import { join } from "node:path";
import {
	type ChildRow,
	type Ctx,
	type EpochMs,
	forbidden,
	invalid,
	isChordError,
	MyMarks,
	PI_WORKSPACE,
	type PiRoamPrincipal,
	sessionOf,
	until,
	Workspace,
	type WorkspaceId,
	withAbortSignal,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import type { ModelChoice } from "@earendil-works/pi-roam/v1/harness";
import { SessionModels } from "@earendil-works/pi-roam/v1/providers";
import type { ServerRuntime } from "@earendil-works/pi-roam/v1/server";
import { nearestDefaults } from "@earendil-works/pi-roam/v1/server/sessions";
import { type LocationChoiceInput, ReadAt, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import type { ConversationView, EntryRecord } from "@earendil-works/pi-roam/v1/web";
import { type Attached, filePart, machineOf } from "./attachments.ts";
import { feedOf, startWithin } from "./feed.ts";
import { displayableEntryImages, hasGeneratedImageRecords } from "./images.ts";
import { PINNED_MARK } from "./pin-mark.ts";
import { applyModel, bindProfile, firstOffered, selectProfile } from "./profiles.ts";
import { detailOf, type StepDetail } from "./steps.ts";
import { type Item, itemsOf, liveOf } from "./transcript.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** How many entries before the view's window a session's screen reads at most. */
const ENTRIES = 100;

/** How long a read waits for a change: below the app's and proxies' timeouts. */
const WAIT_MS = 20_000;

/** The folder of the home folder that spaces made in the app get theirs in. */
const SPACES = "Pi Spaces";

/** A place that holds sessions (a project, a team), as the app lists it. */
export type Place = { readonly id: string; readonly name: string };

/** A session's row, as the app lists it. */
type SessionRow = {
	readonly id: string;
	readonly name: string;
	/** The place it is in; none: right below Pi. */
	readonly place: Place | null;
	readonly touchedAt: number;
	readonly state: "idle" | "working" | "needs-you" | "failed";
	readonly unread: boolean;
	readonly pinned: boolean;
};

/** Everything the app's lists show: the places and the sessions the person is present in, the newest first. */
export async function home(ctx: Caller): Promise<{ places: Place[]; sessions: SessionRow[] }> {
	const places: Place[] = [];
	const sessions: SessionRow[] = [];
	const walk = async (workspace: WorkspaceId, place: Place | null): Promise<void> => {
		const ref = await ctx.get(Workspace, { workspace });
		const below: Promise<void>[] = [];
		// The children are there only while followed: waited for, not read.
		for (const row of (await until(ref.children, () => true, ctx)).rows) {
			if (row.kind === SessionWorkspace.name) {
				const shown = sessionRow(row, place);
				if (shown !== undefined) sessions.push(shown);
			} else if (!row.leaf) {
				const here = { id: row.workspace, name: row.name };
				// An inert place (only on the way to one the person is in) is walked, not offered.
				if (row.presence.kind === "present") places.push(here);
				below.push(walk(row.workspace, here));
			}
		}
		await Promise.all(below);
	};
	await walk(PI_WORKSPACE, null);
	places.sort((a, b) => a.name.localeCompare(b.name));
	sessions.sort((a, b) => b.touchedAt - a.touchedAt);
	return { places, sessions };
}

function sessionRow(row: ChildRow, place: Place | null): SessionRow | undefined {
	if (row.presence.kind !== "present") return undefined;
	const { touchedAt, attention, summary, marks } = row.presence;
	const answeredAt = typeof summary?.answeredAt === "number" ? summary.answeredAt : 0;
	const readAt = marks[ReadAt.name];
	return {
		id: row.workspace,
		name: row.name,
		place,
		touchedAt,
		state: attention === "none" ? "idle" : attention,
		// A session never marked is not unread, as everywhere in Pi.
		unread: typeof readAt === "number" && answeredAt > readAt,
		pinned: marks[PINNED_MARK] === true,
	};
}

/** What the app has of a session already: the versions its last read answered. */
export type Seen = { readonly items: string; readonly live: string };

/**
 * Session `session`'s screen: its name, its main conversation's newest messages, what its agent does now. With `seen`
 * it answers once something differs from it, or after `WAIT_MS` as it is, and leaves out the messages (`items: null`)
 * while they are the ones seen: an answer being written travels alone. `agent`: a subagent's conversation instead.
 */
export async function readSession(session: string, agent: string | undefined, seen: Seen | undefined, ctx: Caller) {
	const { info } = await ctx.get(Workspace, { workspace: session as WorkspaceId });
	const feed = await feedOf(session, agent, ctx);
	const read = withTicks(feed, "read");
	if (read === undefined) throw forbidden("ios: you may not read this session");
	let view = (await until(read.view, (value) => value !== null, startWithin(ctx))) as ConversationView;
	if (seen !== undefined && itemsVersion(view) === seen.items && liveVersion(view) === seen.live) {
		const wait = AbortSignal.timeout(WAIT_MS);
		const changed = (value: unknown) => {
			const now = value as ConversationView | null;
			return now !== null && (itemsVersion(now) !== seen.items || liveVersion(now) !== seen.live);
		};
		try {
			view = (await until(read.view, changed, withAbortSignal(wait, ctx))) as ConversationView;
		} catch (error) {
			// Nothing changed in time: the answer says so, and the app asks again.
			if (!wait.aborted) throw error;
		}
	}
	const versions = { items: itemsVersion(view), live: liveVersion(view) };
	const base = { id: session, name: info.value.name, versions, ...liveOf(view) };
	if (seen?.items === versions.items) return { ...base, items: null, more: false };
	const first = view.entries[0]?.id;
	// The view holds the newest entries; a page before them fills the screen.
	const before =
		first === undefined || first <= 1
			? { items: [], more: false }
			: await read.entries({ maxEntry: (first - 1) as typeof first, order: "descending", limit: ENTRIES }, ctx);
	const earlier = (before.items as EntryRecord[]).toSorted((a, b) => a.id - b.id);
	const reader = ctx.principal?.kind === "person" ? ctx.principal.person : undefined;
	const entries = [...earlier, ...view.entries];
	const conversation = (entries[0] as { conversationId?: number } | undefined)?.conversationId;
	const machine = hasGeneratedImageRecords(entries) ? await machineOf(session, conversation, ctx) : undefined;
	const items: Item[] = itemsOf(entries, reader, { session, ...(machine === undefined ? {} : { machine }) });
	return { ...base, items, more: before.more };
}

/** Call `call` of entry `entry` in session `session`, whole; its result is among the entries right after it. */
export async function readStep(session: string, agent: string | undefined, entry: number, call: string, ctx: Caller): Promise<StepDetail> {
	const read = withTicks(await feedOf(session, agent, ctx), "read");
	if (read === undefined) throw forbidden("ios: you may not read this session");
	const { items } = await read.entries({ minEntry: entry as EntryRecord["id"], order: "ascending", limit: 60 }, ctx);
	const detail = detailOf(items as EntryRecord[], call);
	if (detail === undefined) throw invalid("args", "This step is not in the session any more.");
	return detail;
}

/**
 * Image `image` of entry `entry` in session `session` (`agent`: a subagent's conversation), as the caller reads it:
 * checked against exactly that entry's displayable image parts (never raw indices a client sends, never hidden mention
 * expansions), then read through AgentConversation.image with the caller's Read.
 */
export async function readImage(
	session: string,
	agent: string | undefined,
	entry: number,
	image: string,
	ctx: Caller,
): Promise<{ readonly mime: string; readonly bytes: Uint8Array }> {
	const read = withTicks(await feedOf(session, agent, ctx), "read");
	if (read === undefined) throw forbidden("ios: you may not read this session");
	const { items } = await read.entries({ minEntry: entry as EntryRecord["id"], maxEntry: entry as EntryRecord["id"], order: "ascending", limit: 1 }, ctx);
	const found = (items as EntryRecord[]).find((it) => it.id === entry);
	if (found === undefined) throw invalid("args", "ios: no image there");
	const shown = displayableEntryImages(found).find((it) => it.id === image && it.source.kind === "entry");
	if (shown === undefined || shown.source.kind !== "entry") throw invalid("args", "ios: no image there");
	const bytes = (await read.image(shown.source, ctx)) as Uint8Array;
	return { mime: shown.mime, bytes };
}

/** The projection's own version: bumped when the items' shape changes, so a client's old version refetches them. */
const ITEMS_PROJECTION = 2;

/** A view's committed entries' version: entries never change, so which ones it holds (and the projection) says it all. */
function itemsVersion({ entries }: ConversationView): string {
	return `v${ITEMS_PROJECTION}-${entries[0]?.id ?? 0}-${entries.at(-1)?.id ?? 0}-${entries.length}`;
}

/** What a view's agent does now, as a version. */
function liveVersion(view: ConversationView): string {
	return createHash("sha1").update(JSON.stringify(liveOf(view))).digest("base64url");
}

/** A message to send: `agent` the subagent it is for (none: the main agent), `after` once its run ended, not into it. */
export type Message = {
	readonly text: string;
	readonly files: readonly Attached[];
	readonly requestId: string;
	readonly agent?: string;
	readonly after?: boolean;
};

/** Sends a message to session `session` as the person; a retry with the same `requestId` is taken once. */
export async function sendTo(
	session: string,
	{ text, files, requestId, agent, after }: Message,
	ctx: Caller,
): Promise<void> {
	const send = withTicks(await feedOf(session, agent, ctx), "send");
	if (send === undefined) throw forbidden("ios: you may not write to this session");
	const parts = [text, ...files.flatMap((file) => ["\n", filePart(file)])].filter((part) => part !== "");
	await send.submit({ parts, whenBusy: after ? "followUp" : "steer", requestId }, ctx);
}

/**
 * Stops what subagent `agent` of session `session` does now, or the whole session: its main agent, every subagent at
 * work (`working`), and the main agent again, which a stopped subagent's report may have woken.
 */
export async function stopSession(
	session: string,
	agent: string | undefined,
	working: () => Promise<readonly string[]>,
	ctx: Caller,
): Promise<void> {
	const stop = async (one: string | undefined) => {
		const ref = withTicks(await feedOf(session, one, ctx), "stop");
		if (ref === undefined) throw forbidden("ios: you may not stop this session");
		await ref.abort(ctx);
	};
	await stop(agent);
	if (agent !== undefined) return;
	const agents = await working();
	await Promise.all(agents.map(stop));
	if (agents.length > 0) await stop(undefined);
}

/**
 * A new session in `place` (`""`: right below Pi) with the place's defaults (its model `model` when given) and the
 * agent profile `profile` or the place's default main profile (as ruter.agent-profiles' start screen binds it), named
 * by its first message `text`; without one it waits for it (its files land first), named `name` then: the files'
 * names would be part of the message's.
 */
export async function startSession(
	{ place, name, text, requestId, model, location, profile, runtime }: {
		place: string;
		name?: string;
		text?: string;
		requestId: string;
		model?: ModelChoice;
		location?: LocationChoiceInput;
		profile?: string;
		runtime: ServerRuntime;
	},
	ctx: Caller,
) {
	const workspace = place === "" ? PI_WORKSPACE : (place as WorkspaceId);
	const make = withTicks(await ctx.get(Workspace, { workspace }), "make");
	if (make === undefined) throw forbidden("ios: you may not start sessions here");
	const chosen = await selectProfile(workspace, profile, ctx);
	let baseline: ModelChoice | null = null;
	let chosenModel = model;
	if (chosen !== undefined) {
		try {
			const offered = await newSessionModels(workspace, runtime, ctx);
			baseline = offered.model ?? firstOffered(offered.providers);
			if (chosenModel === undefined) chosenModel = applyModel(chosen, baseline, offered.providers) ?? undefined;
		} catch (error) {
			throw invalid("args", error instanceof Error ? error.message : "ios: the agent profile's model is unavailable");
		}
	}
	const made = await make.makeWorkspace(
		{ kind: SessionWorkspace.name, name: name ?? "New session", input: { nameFromFirstMessage: name === undefined, ...(chosenModel === undefined ? {} : { model: chosenModel }), ...(location === undefined ? {} : { location }) } },
		ctx,
	);
	const session = sessionOf(made.workspace);
	if (chosen !== undefined) {
		try {
			await bindProfile(session, chosen, baseline, ctx);
		} catch (error) {
			await archiveUnused(workspace, session, ctx).catch(() => undefined);
			if (isChordError(error)) throw error;
			throw invalid("args", error instanceof Error ? error.message : "ios: could not bind the agent profile");
		}
	}
	if (text !== undefined) await sendTo(session, { text, files: [], requestId }, ctx);
	return { id: session };
}

/** The models a new session in `workspace` may run on, and its default model. */
async function newSessionModels(workspace: WorkspaceId, runtime: ServerRuntime, ctx: Caller) {
	const providers = await runtime.host.root(async (root) => {
		const ref = await root.get(SessionModels, { workspace, agents: "new" });
		await until(ref.complete, (complete) => complete, root);
		return withTicks(ref, "worker")!.list({}, root);
	}, ctx);
	const { model } = await runtime.host.root((root) => nearestDefaults(workspace, root), ctx);
	return { providers, model };
}

/** Best effort: tuck away a session made for a start that then failed, so no empty session is left behind. */
async function archiveUnused(workspace: WorkspaceId, session: string, ctx: Caller): Promise<void> {
	const parent = withTicks(await ctx.get(Workspace, { workspace }), "move");
	if (parent === undefined) return;
	await parent.archiveWorkspace({ workspace: session as WorkspaceId, archived: true }, ctx);
}

/** Archives session `session`: out of the lists, until a person restores it in Pi. */
export async function archiveSession(session: string, ctx: Caller): Promise<void> {
	const workspace = session as WorkspaceId;
	const { parent } = (await ctx.get(Workspace, { workspace })).info.value;
	const move = parent === null ? undefined : withTicks(await ctx.get(Workspace, { workspace: parent }), "move");
	if (move === undefined) throw forbidden("ios: you may not archive this session");
	await move.archiveWorkspace({ workspace, archived: true }, ctx);
}

/** A new space `name` right below Pi: a project whose sessions work in a folder of its own in `homeFolder`. */
export async function makeSpace(name: string, homeFolder: string, ctx: Caller) {
	const make = withTicks(await ctx.get(Workspace, { workspace: PI_WORKSPACE }), "make");
	if (make === undefined) throw forbidden("ios: you may not make spaces here");
	if (name.trim() === "") throw invalid("args", "Give the space a name with letters or digits.");
	// The folder is the app's own, never the display name (which can collide or be a link): a fresh random one under
	// the spaces folder, made only after the caller was let make here and removed again if the project is refused.
	const spaces = join(homeFolder, SPACES);
	try {
		await mkdir(spaces, { recursive: true });
	} catch (error) {
		// A file already named like the folder is refused just below as no folder, not thrown as an EEXIST.
		if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
	}
	const base = await lstat(spaces);
	if (base.isSymbolicLink() || !base.isDirectory()) throw invalid("args", "ios: the spaces folder is no folder");
	for (let tries = 0; ; tries++) {
		const folder = join(spaces, `space-${randomUUID()}`);
		try {
			// Not recursive: an existing entry (a folder or a link left behind) is refused, never reused.
			await mkdir(folder);
		} catch (error) {
			if ((error as NodeJS.ErrnoException).code === "EEXIST" && tries < 5) continue;
			throw error;
		}
		const made = await lstat(folder);
		if (made.isSymbolicLink() || !made.isDirectory()) {
			await rm(folder, { recursive: true, force: true }).catch(() => undefined);
			if (tries < 5) continue;
			throw invalid("args", "ios: could not make the space folder");
		}
		try {
			const { workspace } = await make.makeWorkspace({ kind: Project.name, name, input: { folder } }, ctx);
			return { id: workspace };
		} catch (error) {
			// The project was refused (or failed): leave no empty folder behind.
			await rm(folder, { recursive: true, force: true }).catch(() => undefined);
			throw error;
		}
	}
}

/** Marks session `session` read up to its answer of `at`. */
export async function markRead(session: string, at: number, ctx: Caller): Promise<void> {
	const workspace = session as WorkspaceId;
	// A future mark would hide every later answer: never past now.
	const marked = Math.min(at, Date.now()) as EpochMs;
	try {
		const marks = await ctx.get(MyMarks, {});
		await marks.set({ workspace, row: workspace, mark: ReadAt.name, value: marked }, ctx);
	} catch (error) {
		// Below the stored mark: another device saw further, so this one is done.
		if (!(isChordError(error, "invalid") && JSON.stringify(error.details ?? "").includes("markBelow"))) throw error;
	}
}

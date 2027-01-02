// Files sent with a message from the iOS app: each lands where Pi's own composer puts an attachment (`Files.attach`: the
// session's uploads folder on the machine it works on) and goes along as Pi's file mention, which shows the agent the
// picture itself. The bytes travel over the files plugin's routes, both ways; this plugin only says where.

import { type Ctx, forbidden, idOf, type PiRoamPrincipal, ThingsList, until, type WorkspaceId, withAbortSignal, withTicks } from "@earendil-works/pi-roam/v1";
import type { MachineId } from "@earendil-works/pi-roam/v1/environments";
import { Files } from "@earendil-works/pi-roam/v1/files";
import type { SentMention } from "@earendil-works/pi-roam/v1/harness";
import type { MentionPart } from "@earendil-works/pi-roam/v1/mentions";
import { AgentKind } from "@earendil-works/pi-roam/v1/sessions";
import { feedOf } from "./feed.ts";

/**
 * The machine session `session`'s conversation `conversation` works on: its own location when it has one, else the
 * session's (its main conversation's), read from the agent thing. `undefined` when not known (no machine, or not yet).
 * Best effort: a read that fails or a missing location leaves it out, never failing the session's screen.
 */
export async function machineOf(
	session: string,
	conversation: string | number | undefined,
	ctx: Ctx<PiRoamPrincipal>,
): Promise<string | undefined> {
	try {
		const workspace = session as WorkspaceId;
		const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
		const [row] = (await until(things.list, (list) => list.rows.length > 0, ctx)).rows;
		if (row === undefined) return undefined;
		const agent = await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row)! });
		const main = await until(agent.main, (key) => key !== null, ctx);
		const settings = (await until(agent.settings, () => true, ctx)).rows;
		const key = conversation === undefined ? main : String(conversation);
		const own = settings.find((it) => it.conversation === key)?.location;
		const fromMain = settings.find((it) => it.conversation === main)?.location;
		const location =
			own ??
			fromMain ??
			(await until(agent.location, (it) => it !== null, withAbortSignal(AbortSignal.timeout(3_000), ctx)));
		return location === null ? undefined : (location.machine as string);
	} catch {
		return undefined;
	}
}

/** The files plugin's mention type (`FileMention` there, not in its contract). */
const FILE = "pi.files.file";

/** Where an attached file is: its machine and full path there, and the name the person knows it by. */
export type Attached = { readonly machine: string; readonly path: string; readonly name: string };

/** Where the app sends (`PUT`) a file `name` for session `session`, within a minute, and where it will be. */
export async function attach(session: string, name: string, ctx: Ctx<PiRoamPrincipal>) {
	// Adding a file writes it to the session's machine: only someone who may send to the conversation.
	const send = withTicks(await feedOf(session, undefined, ctx), "send");
	if (send === undefined) throw forbidden("ios: you may not add files to this session");
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, (list) => list.rows.length > 0, ctx)).rows;
	const agent = await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row!)! });
	const main = await until(agent.main, (key) => key !== null, ctx);
	const own = (await until(agent.settings, () => true, ctx)).rows.find((it) => it.conversation === main)?.location;
	const { machine } = own ?? (await until(agent.location, (location) => location !== null, ctx))!;
	const { url, path } = await (await ctx.get(Files, { workspace, machine })).attach({ name }, ctx);
	return { url, file: { machine, path, name } };
}

/** `file` as a part of a message. */
export function filePart({ machine, path, name }: Attached): MentionPart {
	return { kind: "mention", type: FILE, subject: { machine, path }, label: name } as MentionPart;
}

/** A file an input came with, as the app shows it; `opened`: the agent was given what is in it. */
export type ShownFile = { readonly name: string; readonly machine: MachineId; readonly path: string; readonly opened: boolean };

/** An uploaded file's name on disk: a prefix of Pi's, then the person's name. */
const UPLOADED = /[/\\][0-9a-f]{8}-[^/\\]+$/;

/** The attachments among `mentions`, and `said` without the words that stand for them. */
export function shownFiles(said: string, mentions: readonly SentMention[]): { text: string; files: ShownFile[] } {
	const files: ShownFile[] = [];
	let text = said;
	// From the last on, so the places of those before stay right.
	for (const { type, subject, label, at, end, outcome } of [...mentions].sort((a, b) => b.at - a.at)) {
		const { machine, path } = subject as { machine?: MachineId; path?: string };
		if (type !== FILE || machine === undefined || path === undefined || !UPLOADED.test(path)) continue;
		files.unshift({ name: label, machine, path, opened: outcome === "expanded" || outcome === "cut" });
		text = text.slice(0, at) + text.slice(end);
	}
	return { text: text.trim(), files };
}

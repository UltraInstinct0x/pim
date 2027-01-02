// What the iOS app's Home shows beyond the lists: what each working session does now, the subagents of a session, and
// the questions waiting for the person, answered from the phone.

import {
	type Ctx,
	forbidden,
	idOf,
	invalid,
	NO_TIME,
	type PiRoamPrincipal,
	Question,
	Request,
	type RequestId,
	RequestInbox,
	ThingsList,
	until,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import type { ConversationKey } from "@earendil-works/pi-roam/v1/harness";
import { AgentKind, type RunState, type SubagentRow } from "@earendil-works/pi-roam/v1/sessions";
import { type FormAnswer, formOf, rawAnswerOf, type WaitingForm } from "./forms.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** The most questions listed: beyond that Pi's own Inbox is the place. */
const QUESTIONS_MAX = 50;

/** What a run does now: `tools` the ones it uses (none: it thinks), `since` when it started (0: not known). */
type Doing = { readonly tools: string[]; readonly since: number; readonly rounds: number };

/** A working session's work: its main agent's, and how many of its subagents work. */
export type Work = Doing & { readonly agents: number };

/** A subagent as the app lists it; `id` its conversation. */
type Agent = {
	readonly id: string;
	readonly name: string;
	readonly state: "working" | "failed" | "stopped" | "idle";
	readonly doing: Doing | null;
	readonly touchedAt: number;
};

/** What waits for the person's answer. `choices` `null`: in words; `answerable` false: only in Pi itself. `form`: a typed native form for another plugin's request (when one is known). */
export type Waiting = {
	readonly id: string;
	readonly session: string | null;
	readonly place: string;
	readonly question: string;
	readonly why: string;
	readonly choices: string[] | null;
	readonly answerable: boolean;
	readonly at: number;
	readonly form?: WaitingForm;
};

/** What working session `session` does; `null` once it rests, or for someone who may not read it. */
export async function workOf(session: string, ctx: Caller): Promise<Work | null> {
	const agent = await readable(session, ctx);
	if (agent === undefined) return null;
	const main = await until(agent.main, (key) => key !== null, ctx);
	const conversations = (await until(agent.conversations, () => true, ctx)).rows;
	const agents = conversations.filter((row) => row.conversation !== main && row.run.kind === "busy").length;
	const own = conversations.find((row) => row.conversation === main);
	return { ...(doingOf(own?.run) ?? { tools: [], since: 0, rounds: 0 }), agents };
}

/** A session's subagents as the app lists them: those not archived, the archived ones, and whether the person may archive them. */
export type Agents = {
	readonly agents: Agent[];
	readonly archived: Agent[];
	readonly canArchive: boolean;
};

/** Session `session`'s subagents: those at work first, then the last active; and its archived ones, the last active first. */
export async function agentsOf(session: string, ctx: Caller): Promise<Agents> {
	const held = await agentContract(session, ctx);
	const agent = withTicks(held, "read");
	if (agent === undefined) throw forbidden("ios: you may not read this session");
	const [{ rows }, { rows: archivedRows }] = await Promise.all([
		until(agent.subagents, () => true, ctx),
		until(agent.archivedSubagents, () => true, ctx),
	]);
	const busy = (it: Agent) => (it.state === "working" ? 1 : 0);
	const active = rowsOf(rows).sort((a, b) => busy(b) - busy(a) || b.touchedAt - a.touchedAt);
	const archived = rowsOf(archivedRows).sort((a, b) => b.touchedAt - a.touchedAt);
	// As the page's Archive control: only with the session's archive tick (Participant and above).
	return { agents: active, archived, canArchive: withTicks(held, "archive") !== undefined };
}

function rowsOf(rows: readonly SubagentRow[]): Agent[] {
	return rows.map((row): Agent => {
		const state = row.run.kind === "busy" ? "working" : row.run.kind;
		return { id: row.conversation, name: row.name, state, doing: doingOf(row.run), touchedAt: row.lastActivityAt };
	});
}

/**
 * Archives subagent `conversation` of session `session` (`archived`), or restores it: Pi's own archive of the
 * session's agents (`AgentKind`'s archive tick), which never takes the main conversation and refuses a restore whose
 * name another subagent took meanwhile.
 */
export async function archiveAgent(session: string, conversation: string, archived: boolean, ctx: Caller): Promise<void> {
	const agent = await archivable(session, ctx);
	await agent.archiveAgent({ conversation: conversationKey(conversation), archived }, ctx);
}

/**
 * Archives every finished subagent of session `session`: a done one (answered or stopped) or a failed one, never one
 * at work nor one still starting. Each through the archive tick, as the page's Archive all does row by row. Answers
 * how many it archived.
 */
export async function archiveAllAgents(session: string, ctx: Caller): Promise<{ archived: number }> {
	const agent = await archivable(session, ctx);
	const { rows } = await until(agent.subagents, () => true, ctx);
	const finished = rows.filter((row) => groupOf(row) !== "running");
	for (const row of finished) await agent.archiveAgent({ conversation: row.conversation, archived: true }, ctx);
	return { archived: finished.length };
}

/** Session `session`'s agent thing for someone who may archive its subagents. */
async function archivable(session: string, ctx: Caller) {
	const agent = withTicks(await agentContract(session, ctx), "archive");
	if (agent === undefined) throw forbidden("ios: you may not archive this session's subagents");
	return agent;
}

/** Where a subagent's run puts it, as Pi Roam's page groups them: failed; running (working, or idle before its first report); done (answered or stopped). */
function groupOf(row: SubagentRow): "failed" | "running" | "done" {
	switch (row.run.kind) {
		case "failed":
			return "failed";
		case "busy":
			return "running";
		case "stopped":
			return "done";
		case "idle":
			return row.lastActivityAt === NO_TIME ? "running" : "done";
	}
}

/** A conversation id checked as Pi's conversation keys are (a positive number's text). */
function conversationKey(value: string): ConversationKey {
	if (!/^[1-9][0-9]{0,19}$/.test(value)) throw invalid("args", "ios: no such subagent");
	return value as ConversationKey;
}

/** What waits for the person, the longest waiting first. */
export async function waiting(ctx: Caller): Promise<Waiting[]> {
	const { rows } = await (await ctx.get(RequestInbox, {})).actionablePage({ limit: QUESTIONS_MAX }, ctx);
	return rows
		.map((row): Waiting => {
			const asked = row.type === Question.name;
			const { question, choices } = (asked ? row.input : {}) as { question?: string; choices?: string[] };
			const form = asked ? undefined : formOf(row.type, row.input, row.canAnswer);
			return {
				id: row.request,
				session: row.conversation?.session ?? null,
				place: row.place,
				question: form?.question ?? question ?? row.description,
				why: form?.why ?? row.why,
				choices: choices ?? null,
				answerable: asked && row.canAnswer,
				at: row.raisedAt,
				...(form === undefined ? {} : { form: form.form }),
			};
		})
		.sort((a, b) => a.at - b.at);
}

/** Answers question `request` with `text`; Pi checks that it is one of the choices, and that it is still open. */
export async function answer(request: string, text: string, ctx: Caller): Promise<void> {
	await (await respond(request, ctx)).answer({ answer: { text } }, ctx);
}

/** Answers a custom request with its native form's typed answer; the request type's own validation checks it. */
export async function answerForm(request: string, form: FormAnswer, ctx: Caller): Promise<void> {
	const ref = withTicks(await ctx.get(Request, { request: request as RequestId }), "respond", "view");
	if (ref === undefined) throw forbidden("ios: this was answered already, or isn't yours to answer");
	const view = await ref.read({}, ctx);
	await ref.answer({ answer: rawAnswerOf(view.type, view.input, form) }, ctx);
}

/** Declines `request`: the agent is told, and goes on without an answer. */
export async function decline(request: string, ctx: Caller): Promise<void> {
	await (await respond(request, ctx)).decline({}, ctx);
}

async function respond(request: string, ctx: Caller) {
	const ref = withTicks(await ctx.get(Request, { request: request as RequestId }), "respond");
	if (ref === undefined) throw forbidden("ios: this was answered already, or isn't yours to answer");
	return ref;
}

/** Session `session`'s agent thing for a reader; reading it starts nothing. */
async function readable(session: string, ctx: Caller) {
	return withTicks(await agentContract(session, ctx), "read");
}

/** The same read, for the session things route. */
export async function readableSession(session: string, ctx: Caller) {
	return readable(session, ctx);
}

/** Session `session`'s agent thing's contract, for its ticks' checks; reading it starts nothing. */
async function agentContract(session: string, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, () => true, ctx)).rows;
	if (row === undefined) return undefined;
	return ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row)! });
}

function doingOf(run: RunState | undefined): Doing | null {
	if (run?.kind !== "busy") return null;
	const { work } = run;
	const tools = work?.step.kind === "tools" ? [...work.step.names] : [];
	return { tools, since: work?.startedAt ?? 0, rounds: work?.rounds ?? 0 };
}

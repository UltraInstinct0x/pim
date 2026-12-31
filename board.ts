// What the iOS app's Home shows beyond the lists: what each working session does now, the subagents of a session, and
// the questions waiting for the person, answered from the phone.

import {
	type Ctx,
	forbidden,
	idOf,
	invalid,
	type PiRoamPrincipal,
	Question,
	Request,
	type RequestId,
	RequestInbox,
	type RequestView,
	ThingsList,
	until,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { AgentKind, type RunState } from "@earendil-works/pi-roam/v1/sessions";

type Caller = Ctx<PiRoamPrincipal>;

/** The most questions listed: beyond that Pi's own Inbox is the place. */
const QUESTIONS_MAX = 50;

/**
 * The Ask plugin's request type (`howaboua.ask.questions`): the structured questions its `ask` tool raises. Its input is
 * a list of prompts, each with optional choices; its answer, one response per prompt with the labels chosen or words.
 */
const ASK_REQUEST = "howaboua.ask.questions";

type AskChoice = { readonly label: string; readonly description?: string };
type AskPrompt = {
	readonly title: string;
	readonly body?: string;
	readonly multiple?: boolean;
	readonly choices?: readonly AskChoice[];
};
type AskInput = { readonly allowOther?: boolean; readonly prompts?: readonly AskPrompt[] };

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

/** What waits for the person's answer. `choices` `null`: in words; `answerable` false: only in Pi itself. */
export type Waiting = {
	readonly id: string;
	readonly session: string | null;
	readonly place: string;
	readonly question: string;
	readonly why: string;
	readonly choices: string[] | null;
	readonly answerable: boolean;
	readonly at: number;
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

/** Session `session`'s subagents: those at work first, then the last active. */
export async function agentsOf(session: string, ctx: Caller): Promise<{ agents: Agent[] }> {
	const agent = await readable(session, ctx);
	if (agent === undefined) throw forbidden("ios: you may not read this session");
	const { rows } = await until(agent.subagents, () => true, ctx);
	const agents = rows.map((row): Agent => {
		const state = row.run.kind === "busy" ? "working" : row.run.kind;
		return { id: row.conversation, name: row.name, state, doing: doingOf(row.run), touchedAt: row.lastActivityAt };
	});
	const busy = (it: Agent) => (it.state === "working" ? 1 : 0);
	return { agents: agents.sort((a, b) => busy(b) - busy(a) || b.touchedAt - a.touchedAt) };
}

/** What waits for the person, the longest waiting first. */
export async function waiting(ctx: Caller): Promise<Waiting[]> {
	const { rows } = await (await ctx.get(RequestInbox, {})).actionablePage({ limit: QUESTIONS_MAX }, ctx);
	return rows
		.map((row): Waiting => {
			const base = {
				id: row.request,
				session: row.conversation?.session ?? null,
				place: row.place,
				at: row.raisedAt,
			};
			if (row.type === Question.name) {
				const { question, choices } = row.input as { question?: string; choices?: string[] };
				return {
					...base,
					question: question ?? row.description,
					why: row.why,
					choices: choices ?? null,
					answerable: row.canAnswer,
				};
			}
			const prompts = askPrompts(row);
			if (prompts !== undefined) {
				const [prompt, ...more] = prompts;
				// The app's card holds one prompt answered with one choice or in words. Several prompts, or a prompt
				// that takes several choices at once, are answered in Pi Roam itself.
				const single = more.length === 0 && prompt !== undefined && prompt.multiple !== true;
				const choices = prompt?.choices?.map(({ label }) => label) ?? [];
				return {
					...base,
					question: more.length === 0 ? (prompt?.title ?? row.description) : prompts.map(({ title }) => title).join("\n"),
					why: more.length === 0 ? (prompt?.body ?? row.why) : prompts.flatMap(({ body }) => (body ? [body] : [])).join("\n"),
					choices: choices.length > 0 ? choices : null,
					answerable: row.canAnswer && single,
				};
			}
			return { ...base, question: row.description, why: row.why, choices: null, answerable: false };
		})
		.sort((a, b) => a.at - b.at);
}

/** The prompts of an Ask request, if `row` is one and its input has the shape its plugin raised. */
function askPrompts(row: Pick<RequestView, "type" | "input">): readonly AskPrompt[] | undefined {
	if (row.type !== ASK_REQUEST) return undefined;
	const input = row.input as AskInput | null;
	if (typeof input !== "object" || input === null) return undefined;
	const prompts = input.prompts;
	if (!Array.isArray(prompts) || prompts.length === 0) return undefined;
	const shaped = prompts.every(
		(prompt) =>
			typeof prompt === "object" &&
			prompt !== null &&
			typeof prompt.title === "string" &&
			(prompt.choices === undefined ||
				(Array.isArray(prompt.choices) &&
					prompt.choices.every((choice) => typeof choice === "object" && choice !== null && typeof choice.label === "string"))),
	);
	return shaped ? prompts : undefined;
}

/** Answers question `request` with `text`; Pi checks that it is one of the choices, and that it is still open. */
export async function answer(request: string, text: string, ctx: Caller): Promise<void> {
	const ref = await respond(request, ctx);
	const view = await (await ctx.get(Request, { request: request as RequestId })).read?.({}, ctx);
	if (view === undefined) throw forbidden("ios: this was answered already, or isn't yours to answer");
	await ref.answer({ answer: answerOf(view, text) }, ctx);
}

/**
 * `text` as the answer of request `view`: Pi's own question takes it as words, and an Ask request as selected labels or,
 * when it is none of its choices, the prompt's written answer (`other`).
 */
function answerOf(view: RequestView, text: string): unknown {
	if (view.type !== ASK_REQUEST) return { text };
	const [prompt, ...more] = askPrompts(view) ?? [];
	if (prompt === undefined) return { text };
	if (more.length > 0) throw invalid("args", "ios: this question has more than one prompt; answer it in Pi Roam");
	const choice = prompt.choices?.find(({ label }) => label === text);
	return { responses: [choice === undefined ? { selections: [], other: text } : { selections: [choice.label] }] };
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
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, () => true, ctx)).rows;
	if (row === undefined) return undefined;
	return withTicks(await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row)! }), "read");
}

function doingOf(run: RunState | undefined): Doing | null {
	if (run?.kind !== "busy") return null;
	const { work } = run;
	const tools = work?.step.kind === "tools" ? [...work.step.names] : [];
	return { tools, since: work?.startedAt ?? 0, rounds: work?.rounds ?? 0 };
}

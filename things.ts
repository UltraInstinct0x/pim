// A session's own things, as the app's Session things sheet lists them: the Markdown documents (and goals) living in
// the session, the questions asked there (waiting or answered), and the HTML widgets it holds. Read as the person
// asking, through Pi's own objects: each thing is only listed when they may read the session.

import {
	type Ctx,
	forbidden,
	type PiRoamPrincipal,
	Question,
	RequestInbox,
	type RequestId,
	type RequestView,
} from "@earendil-works/pi-roam/v1";
import { readableSession } from "./board.ts";
import { type SessionDocument, sessionDocuments } from "./documents.ts";
import { formOf, type WaitingForm } from "./forms.ts";
import { widgetsOf } from "./widgets.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** How many requests one inbox page holds and how many pages of each section are walked for a session's questions. */
const INBOX_LIMIT = 100;
const INBOX_PAGES = 3;

/** A question as the sheet lists it: open (waiting for an answer) or settled. */
export type ThingQuestion = {
	readonly id: string;
	readonly session: string | null;
	readonly place: string;
	readonly question: string;
	readonly why: string;
	readonly choices: string[] | null;
	readonly answerable: boolean;
	readonly at: number;
	readonly status: "open" | "answered" | "declined" | "expired" | "closed";
	/** The native form another plugin's request asks for (open requests only). */
	readonly form?: WaitingForm;
	/** The answer given, when a resolved question's answer is readable. */
	readonly answer?: string;
	/** When it settled. */
	readonly answeredAt?: number;
};

/** A session's documents, questions and widgets as the sheet shows them. */
export type SessionThings = {
	readonly session: string;
	readonly documents: SessionDocument[];
	readonly questions: ThingQuestion[];
	readonly widgets: Awaited<ReturnType<typeof widgetsOf>>["widgets"];
};

/** Session `session`'s documents, questions and widgets; refused when the person may not read the session. */
export async function sessionThings(session: string, ctx: Caller): Promise<SessionThings> {
	if (!(await mayRead(session, ctx))) throw forbidden("ios: you may not read this session");
	const [documents, questions, widgets] = await Promise.all([
		sessionDocuments(session, ctx),
		sessionQuestions(session, ctx),
		widgetsOf(session, ctx).then((found) => found.widgets),
	]);
	return { session, documents, questions, widgets };
}

/** Whether the person may read session `session`: the same check the agents route makes. */
async function mayRead(session: string, ctx: Caller): Promise<boolean> {
	try {
		return (await readableSession(session, ctx)) !== undefined;
	} catch {
		return false;
	}
}

/** Open questions first (longest waiting first), then settled ones (newest first). */
async function sessionQuestions(session: string, ctx: Caller): Promise<ThingQuestion[]> {
	const [open, closed] = await Promise.all([inboxRows(ctx, false), inboxRows(ctx, true)]);
	const here = (row: RequestView) => row.workspace === session || row.conversation?.session === session;
	const asking = open
		.filter(here)
		.map(openQuestion)
		.sort((a, b) => a.at - b.at);
	const settled = closed
		.filter(here)
		.map(closedQuestion)
		.sort((a, b) => (b.answeredAt ?? b.at) - (a.answeredAt ?? a.at));
	return [...asking, ...settled];
}

/** Up to `INBOX_PAGES` pages of the person's inbox (open or closed). */
async function inboxRows(ctx: Caller, closed: boolean): Promise<RequestView[]> {
	const inbox = await ctx.get(RequestInbox, {});
	const rows: RequestView[] = [];
	let after: RequestId | undefined;
	for (let page = 0; page < INBOX_PAGES; page++) {
		const found: { rows: RequestView[]; next?: RequestId } = await inbox.page(
			{ closed, limit: INBOX_LIMIT, ...(after === undefined ? {} : { after }) },
			ctx,
		);
		rows.push(...found.rows);
		if (found.next === undefined) break;
		after = found.next;
	}
	return rows;
}

/** The words and choices a request asks. */
function questionFields(row: RequestView, form: ReturnType<typeof formOf>) {
	const shape = record(row.input);
	const builtIn = row.type === Question.name;
	const choices =
		builtIn && Array.isArray(shape?.choices) ? shape.choices.filter((it): it is string => typeof it === "string") : [];
	const firstPrompt = Array.isArray(shape?.prompts) ? text(record(shape.prompts[0])?.title) : undefined;
	const question =
		form?.question ?? text(shape?.question) ?? firstPrompt ?? text(shape?.title) ?? row.description;
	return {
		question,
		why: form?.why ?? row.why,
		choices: choices.length > 0 ? choices : null,
	};
}

function openQuestion(row: RequestView): ThingQuestion {
	const builtIn = row.type === Question.name;
	const form = builtIn ? undefined : formOf(row.type, row.input, row.canAnswer);
	const fields = questionFields(row, form);
	return {
		id: row.request,
		session: row.conversation?.session ?? null,
		place: row.place,
		question: fields.question,
		why: fields.why,
		choices: fields.choices,
		answerable: builtIn && row.canAnswer,
		at: row.raisedAt,
		status: "open",
		...(form === undefined ? {} : { form: form.form }),
	};
}

function closedQuestion(row: RequestView): ThingQuestion {
	const fields = questionFields(row, undefined);
	const outcome = row.outcome;
	const status: ThingQuestion["status"] =
		outcome === null
			? "closed"
			: outcome.kind === "resolved"
				? "answered"
				: outcome.kind === "declined"
					? "declined"
					: outcome.kind === "expired"
						? "expired"
						: "closed";
	const answer =
		answerWords(row.yourAnswer) ??
		answerWords(row.answers?.at(-1)?.answer) ??
		answerWords(outcome?.kind === "resolved" ? outcome.answers?.at(-1)?.answer : undefined);
	return {
		id: row.request,
		session: row.conversation?.session ?? null,
		place: row.place,
		question: fields.question,
		why: fields.why,
		choices: fields.choices,
		answerable: false,
		at: row.raisedAt,
		status,
		...(answer === undefined ? {} : { answer }),
		...(outcome === null ? {} : { answeredAt: outcome.at }),
	};
}

function record(value: unknown): Record<string, unknown> | undefined {
	return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
}

function text(value: unknown): string | undefined {
	return typeof value === "string" && value.trim() !== "" ? value : undefined;
}

/** The words of an answer value: a text, or an object carrying one. */
function answerWords(value: unknown): string | undefined {
	if (typeof value === "string" && value.trim() !== "") return value;
	return text(record(value)?.text);
}

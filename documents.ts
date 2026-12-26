// The documents the iOS app shows: Pi's own Markdown documents, wherever the person may read them. One with checkboxes
// (`- [ ] step`) is a goal, its first open step the next one: nothing of a goal is stored beside its document, so the
// agents, the page and the app work on the same text.

import {
	type Ctx,
	forbidden,
	idOf,
	invalid,
	isChordError,
	type PiRoamPrincipal,
	reportError,
	ThingsList,
	until,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { type DocumentId, DocumentKind } from "@earendil-works/pi-roam/v1/markdown-documents";
import { home, type Place } from "./sessions.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** How many of the newest sessions are looked in for documents. */
const SESSIONS_MAX = 80;

/** An open step: its line in the text, and its words. */
type OpenStep = { readonly line: number; readonly text: string };

type DocumentRow = {
	readonly id: string;
	/** The workspace it lives in: a place or a session. */
	readonly workspace: string;
	/** The session it lives in; none: right in a place. */
	readonly session: string | null;
	readonly name: string;
	readonly place: Place | null;
	readonly done: number;
	readonly total: number;
	readonly next: OpenStep | null;
};

/** Every document the person may read in their places and newest sessions, the ones of the newest sessions first. */
export async function documents(ctx: Caller): Promise<{ documents: DocumentRow[] }> {
	const { places, sessions } = await home(ctx);
	const homes = [
		...sessions.slice(0, SESSIONS_MAX).map(({ id, place }) => ({ id, session: id, place })),
		...places.map((place) => ({ id: place.id, session: null, place })),
	];
	const found = await Promise.all(homes.map((at) => documentsIn(at, ctx)));
	return { documents: found.flat() };
}

async function documentsIn(
	at: { readonly id: string; readonly session: string | null; readonly place: Place | null },
	ctx: Caller,
): Promise<DocumentRow[]> {
	try {
		const workspace = at.id as WorkspaceId;
		const things = await ctx.get(ThingsList, { workspace, kind: DocumentKind.name, from: "here" });
		const { rows } = await until(things.list, () => true, ctx);
		return await Promise.all(
			rows.map(async (row) => {
				const { markdown } = await readable(await held(at.id, idOf(DocumentKind, row)!, ctx)).readText({}, ctx);
				const { workspace, session, place } = { workspace: at.id, session: at.session, place: at.place };
				return { id: row.thing, workspace, session, name: row.name, place, ...progressOf(markdown) };
			}),
		);
	} catch (error) {
		// Archived or closed to the person since the list was read: not there, and no reason to show none of the others.
		if (!isChordError(error, "forbidden")) reportError(`ios: the documents of ${at.id} could not be read`, error, ctx);
		return [];
	}
}

/** Document `document` in `workspace`, whole, and whether the person may change it. */
export async function readDocument(workspace: string, document: string, ctx: Caller) {
	const ref = await held(workspace, document as DocumentId, ctx);
	const { markdown } = await readable(ref).readText({}, ctx);
	return { markdown, writable: withTicks(ref, "write") !== undefined, ...progressOf(markdown) };
}

/** Checks (`done`) or opens the step on line `line`, which must still say `text`: else the text changed meanwhile. */
export async function setStep(
	workspace: string,
	document: string,
	{ line, text, done }: OpenStep & { readonly done: boolean },
	ctx: Caller,
): Promise<void> {
	const write = withTicks(await held(workspace, document as DocumentId, ctx), "write");
	if (write === undefined) throw forbidden("ios: you may not change this document");
	const { markdown } = await write.readText({}, ctx);
	const edit = stepEdit(markdown, line, text, done);
	if (edit === undefined) throw invalid("args", "This step changed meanwhile. Pull to refresh.");
	if (edit.old !== edit.new) await write.edit({ edits: [edit] }, ctx);
}

function held(workspace: string, document: DocumentId, ctx: Caller) {
	return ctx.get(DocumentKind.contract, { workspace: workspace as WorkspaceId, thing: document });
}

function readable(ref: Awaited<ReturnType<typeof held>>) {
	const read = withTicks(ref, "read");
	if (read === undefined) throw forbidden("ios: you may not read this document");
	return read;
}

/** A checkbox line: what is before its mark, the mark, what is between, its words. */
const STEP = /^(\s*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\]\s+)(.+?)\s*$/;

/** How far `markdown`'s steps are; checkboxes inside a code block are none. */
export function progressOf(markdown: string): { done: number; total: number; next: OpenStep | null } {
	let done = 0;
	let total = 0;
	let next: OpenStep | null = null;
	let code = false;
	for (const [line, source] of markdown.split("\n").entries()) {
		if (source.trimStart().startsWith("```")) code = !code;
		const step = code ? null : STEP.exec(source);
		if (step === null) continue;
		total++;
		if (step[2] !== " ") done++;
		else next ??= { line, text: step[4]! };
	}
	return { done, total, next };
}

/**
 * The replacement that sets the step on `line` (saying `text`): the document takes one whose `old` occurs once, so the
 * lines around it join until it does. `undefined`: that line is not that step any more.
 */
export function stepEdit(markdown: string, line: number, text: string, done: boolean) {
	const lines = markdown.split("\n");
	const step = STEP.exec(lines[line] ?? "");
	if (step === null || step[4] !== text) return undefined;
	const set = [...lines];
	set[line] = lines[line]!.replace(STEP, (_all, before, _mark, between) => `${before}${done ? "x" : " "}${between}${text}`);
	for (let from = line, to = line + 1; ; from = Math.max(0, from - 1), to = Math.min(lines.length, to + 1)) {
		const old = lines.slice(from, to).join("\n");
		const once = markdown.indexOf(old) === markdown.lastIndexOf(old);
		if (once || (from === 0 && to === lines.length)) return { old, new: set.slice(from, to).join("\n") };
	}
}

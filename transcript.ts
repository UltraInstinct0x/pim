// A conversation as the iOS app draws it: what was said, by whom, and between that the steps an agent took, one short
// line each. Tool outputs, thinking and system entries stay on the server: a phone's screen needs none of them.

import { inputAuthor, inputMentions, saidParts } from "@earendil-works/pi-roam/v1/harness";
import type { ConversationView, EntryRecord, LiveState } from "@earendil-works/pi-roam/v1/web";
import { type ShownFile, shownFiles } from "./attachments.ts";

/** One step of an agent: the tool it used and, in a few words, on what. */
export type Step = { readonly tool: string; readonly detail: string };

/** One thing on a session's screen, `id` stable across reads. */
export type Item =
	| { readonly kind: "input"; readonly id: string; readonly author: string; readonly mine: boolean; readonly text: string; readonly files: ShownFile[] }
	| { readonly kind: "answer"; readonly id: string; readonly text: string; readonly at: number }
	| { readonly kind: "steps"; readonly id: string; readonly steps: Step[] };

/** Longest detail of a step. */
const DETAIL_MAX = 120;

/** The parts of a message's content this file reads. */
type Part = { readonly type: string; readonly text?: string; readonly name?: string; readonly arguments?: unknown };

/** `entries` (oldest first) as items: the steps between two texts are one item. */
export function itemsOf(entries: readonly EntryRecord[]): Item[] {
	const items: Item[] = [];
	for (const entry of entries) {
		const message = entry.model?.[0];
		if (message?.role === "user") {
			const input = inputOf(entry, partsOf(message.content));
			if (input !== undefined) items.push(input);
		} else if (message?.role === "assistant") {
			const parts = partsOf(message.content);
			const text = textOf(parts);
			if (text !== "") items.push({ kind: "answer", id: `${entry.id}`, text, at: message.timestamp });
			const steps = stepsOf(parts);
			if (steps.length === 0) continue;
			const last = items.at(-1);
			if (last?.kind === "steps") last.steps.push(...steps);
			else items.push({ kind: "steps", id: `${entry.id}-steps`, steps });
		}
	}
	return items;
}

/** What `view`'s agent does now: whether it runs, the answer it is writing, and why its last run failed (`""`: no). */
export function liveOf(view: ConversationView): { working: boolean; writing: string; failure: string } {
	const live = view.docs["pi.live"] as LiveState | undefined;
	const message = live?.generation?.message as { readonly content?: unknown } | undefined;
	const failure = live?.runFailure;
	return {
		working: live?.run !== undefined,
		writing: message === undefined ? "" : textOf(partsOf(message.content)),
		failure:
			failure === undefined || failure.reason === "aborted" ? "" : (failure.detail ?? failure.reason.replaceAll("_", " ")),
	};
}

/** A user entry as an item: `undefined` for a context's own notes (a compaction's summary, a handoff). */
function inputOf(entry: EntryRecord, parts: readonly Part[]): Item | undefined {
	const author = inputAuthor(entry);
	if (author === undefined && entry.kind !== "pi.user") return undefined;
	// The model reads a sender block before the words and mentions' contents after them: neither was said.
	const said = author === undefined ? parts : saidParts(parts, entry);
	// Untrimmed: a mention's place counts from the start.
	const whole = said.map((part) => (part.type === "text" ? (part.text ?? "") : "")).join("");
	const { text, files } = shownFiles(whole, inputMentions(entry));
	if (text === "" && files.length === 0) return undefined;
	const name = author !== undefined && "name" in author ? String(author.name) : "";
	return { kind: "input", id: `${entry.id}`, author: name, mine: author === undefined || author.kind === "person", text, files };
}

function partsOf(content: unknown): readonly Part[] {
	if (typeof content === "string") return [{ type: "text", text: content }];
	return Array.isArray(content) ? (content as readonly Part[]) : [];
}

function textOf(parts: readonly Part[]): string {
	return parts
		.map((part) => (part.type === "text" ? (part.text ?? "") : part.type === "image" ? "[image]" : ""))
		.join("")
		.trim();
}

function stepsOf(parts: readonly Part[]): Step[] {
	return parts.flatMap((part) =>
		part.type === "toolCall" ? [{ tool: part.name ?? "tool", detail: detailOf(part.arguments) }] : [],
	);
}

/** The argument that says most about a call: its path, command or query, else its first text; one line. */
function detailOf(args: unknown): string {
	if (typeof args !== "object" || args === null) return "";
	const given = args as Readonly<Record<string, unknown>>;
	const named = ["path", "command", "query", "url", "code"].map((name) => given[name]);
	const value = [...named, ...Object.values(given)].find((it): it is string => typeof it === "string");
	const line = value?.trim().split("\n", 1)[0] ?? "";
	return line.length > DETAIL_MAX ? `${line.slice(0, DETAIL_MAX - 1)}…` : line;
}

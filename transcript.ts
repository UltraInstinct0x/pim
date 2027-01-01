// A conversation as the iOS app draws it: what was said, by whom, and between that the steps an agent took, one short
// line each (`steps.ts`). Tool outputs, thinking and system entries stay on the server until they are asked for. A
// widget's send (`pi.html-widgets.send`, the person's frame sent a value to the agent) is its own item: the app draws
// the widget in a card instead of the words the agent was sent.

import { drawnInput, inputAuthor, inputMentions, saidParts } from "@earendil-works/pi-roam/v1/harness";
import { SEND_MAX, WidgetSend } from "@earendil-works/pi-roam/v1/html-widgets";
import type { ConversationView, EntryRecord, LiveState } from "@earendil-works/pi-roam/v1/web";
import { type ShownFile, shownFiles } from "./attachments.ts";
import { type Step, settle, stepsOf, tailOf } from "./steps.ts";

/** Who sent an input, as the app tells senders apart (the harness's `InputAuthor` kinds). */
export type AuthorKind = "person" | "agent" | "subagent" | "conversation" | "plugin";

/** How the run a subagent's report ends in: answered, failed, or stopped by a person. */
export type Outcome = "answered" | "failed" | "stopped";

/** One thing on a session's screen, `id` stable across reads. */
export type Item =
	| {
			readonly kind: "input";
			readonly id: string;
			readonly author: string;
			readonly mine: boolean;
			/** Who sent it: absent for a `pi.user` entry, which has no sender block, and for a kind this version leaves out. */
			readonly authorKind?: AuthorKind;
			/** A subagent's report or a sibling conversation's message: its conversation, which the app opens as an agent. */
			readonly conversation?: string;
			/** Another session's agent: the session it wrote from, which the app opens. */
			readonly session?: string;
			/** How a subagent's run ended, when it reported. */
			readonly outcome?: Outcome;
			/** Said by a plugin's thing (a bot), not a person or an agent: the app keeps it out of the chat. */
			readonly plugin?: true;
			readonly text: string;
			readonly files: ShownFile[];
		}
	| { readonly kind: "answer"; readonly id: string; readonly text: string; readonly at: number }
	| { readonly kind: "steps"; readonly id: string; readonly steps: Step[] }
	| {
			readonly kind: "widget";
			readonly id: string;
			readonly author: string;
			readonly mine: boolean;
			/** The widget it was sent from, its name then, the version its frame showed, and the value as the widget sent it. */
			readonly widget: string;
			readonly name: string;
			readonly version: number;
			readonly json: string;
		};

/** The parts of a message's content this file reads. */
type Part = { readonly type: string; readonly text?: string };

/** `entries` (oldest first) as items: the steps between two texts are one item. */
export function itemsOf(entries: readonly EntryRecord[]): Item[] {
	const items: Item[] = [];
	const calls = new Map<string, Step>();
	for (const entry of entries) {
		if (entry.kind === WidgetSend.kind) {
			const sent = widgetOf(entry);
			if (sent !== undefined) {
				items.push(sent);
				continue;
			}
		}
		const message = entry.model?.[0];
		if (message?.role === "user") {
			const input = inputOf(entry, partsOf(message.content));
			if (input !== undefined) items.push(input);
		} else if (message?.role === "assistant") {
			const parts = partsOf(message.content);
			const text = textOf(parts);
			if (text !== "") items.push({ kind: "answer", id: `${entry.id}`, text, at: message.timestamp });
			const steps = stepsOf(entry);
			for (const step of steps) calls.set(step.id, step);
			if (steps.length === 0) continue;
			const last = items.at(-1);
			if (last?.kind === "steps") last.steps.push(...steps);
			else items.push({ kind: "steps", id: `${entry.id}-steps`, steps });
		} else settle(calls, entry);
	}
	return items;
}

/** What `view`'s agent does now: whether it runs, the answer it is writing, and why its last run failed (`""`: no). */
export function liveOf(view: ConversationView): { working: boolean; writing: string; tail: string; failure: string } {
	const live = view.docs["pi.live"] as LiveState | undefined;
	const message = live?.generation?.message as { readonly content?: unknown } | undefined;
	const failure = live?.runFailure;
	return {
		working: live?.run !== undefined,
		writing: message === undefined ? "" : textOf(partsOf(message.content)),
		tail: tailOf(live),
		failure:
			failure === undefined || failure.reason === "aborted" ? "" : (failure.detail ?? failure.reason.replaceAll("_", " ")),
	};
}

/** The longest widget id, name or person name a drawn send may carry: past it the record is not one the app draws. */
const NAME_MAX = 256;

/** The author kinds the app knows; anything else stored is left out of `authorKind`. */
const AUTHOR_KINDS: ReadonlySet<string> = new Set<AuthorKind>(["person", "agent", "subagent", "conversation", "plugin"]);

/** The outcomes a subagent's report may carry; anything else stored is left out. */
const OUTCOMES: ReadonlySet<string> = new Set<Outcome>(["answered", "failed", "stopped"]);

/** `ConversationKey`'s shape, repeated here: the app asks for a conversation by it, so only one of this shape is sent. */
const CONVERSATION_KEY = /^[1-9][0-9]{0,19}$/;

/** `value` as a JSON object (`undefined` for anything else: null, an array, a primitive). */
function recordOf(value: unknown): Record<string, unknown> | undefined {
	return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
}

/** A string field `value` no longer than `max`, or `undefined` when it is not one. */
function textOfField(value: unknown, max: number): string | undefined {
	return typeof value === "string" && value.length <= max ? value : undefined;
}

/** A string the app may send as one route component (as `PiClient.isRouteComponent` checks): no empty part, no `.`
 * or `..`, no separator or control character, and no longer than `max`. */
function routeComponentOf(value: unknown, max: number): string | undefined {
	const text = textOfField(value, max);
	if (text === undefined || text === "" || text === "." || text === ".." || /[/\\]/.test(text)) return undefined;
	return /[\u0000-\u001f]/.test(text) ? undefined : text;
}

/** A widget's send as an item, `undefined` for one whose record lacks a field the app draws (it stays its words). */
function widgetOf(entry: EntryRecord): Item | undefined {
	const drawn = drawnInput(entry);
	if (drawn === undefined) return undefined;
	// The record is the plugin's (a trust boundary as any stored text is): each field is checked before the app gets it,
	// since the app's item decodes `version` as an integer and a bad record must not take the whole transcript down.
	const data = recordOf(drawn.data);
	const author = recordOf(drawn.author);
	if (data === undefined || author === undefined) return undefined;
	const widget = textOfField(data.widget, NAME_MAX);
	const name = textOfField(data.name, NAME_MAX);
	const json = textOfField(data.json, SEND_MAX);
	const version = typeof data.version === "number" && Number.isSafeInteger(data.version) && data.version >= 1 ? data.version : undefined;
	if (widget === undefined || name === undefined || json === undefined || version === undefined) return undefined;
	const person = author.kind === "person";
	const authorName = person ? textOfField(author.name, NAME_MAX) : "";
	if (authorName === undefined) return undefined;
	return {
		kind: "widget",
		id: `${entry.id}`,
		author: authorName,
		mine: person,
		widget,
		name,
		version,
		json,
	};
}

/** A user entry as an item: `undefined` for a context's own notes (a compaction's summary, a handoff). */
function inputOf(entry: EntryRecord, parts: readonly Part[]): Item | undefined {
	// A sender block a plugin wrote is stored data too: a malformed one leaves the words with no sender, never a throw.
	const author = recordOf(inputAuthor(entry));
	const drawn = drawnInput(entry);
	if (author === undefined && entry.kind !== "pi.user" && drawn === undefined) return undefined;
	// The model reads a sender block before the words and mentions' contents after them: neither was said.
	const said = author === undefined && drawn === undefined ? parts : saidParts(parts, entry);
	// Untrimmed: a mention's place counts from the start.
	const whole = said.map((part) => (part.type === "text" ? (part.text ?? "") : "")).join("");
	const { text, files } = shownFiles(whole, inputMentions(entry));
	if (text === "" && files.length === 0) return undefined;
	const name = textOfField(author?.name, NAME_MAX) ?? "";
	// Each part of the author is the stored record's until checked: a kind this version doesn't know leaves the
	// words with no kind, and a conversation key that isn't one is left out rather than sent to the app.
	const kind = typeof author?.kind === "string" && AUTHOR_KINDS.has(author.kind) ? (author.kind as AuthorKind) : undefined;
	const plugin = kind === "plugin";
	const conversation = kind === "subagent" || kind === "conversation" ? keyOf(author?.conversation) : undefined;
	const session = kind === "agent" ? routeComponentOf(author?.session, NAME_MAX) : undefined;
	const outcome =
		kind === "subagent" && typeof author?.outcome === "string" && OUTCOMES.has(author.outcome)
			? (author.outcome as Outcome)
			: undefined;
	return {
		kind: "input",
		id: `${entry.id}`,
		author: name,
		mine: author === undefined || author.kind === "person",
		...(kind === undefined ? {} : { authorKind: kind }),
		...(conversation === undefined ? {} : { conversation }),
		...(session === undefined ? {} : { session }),
		...(outcome === undefined ? {} : { outcome }),
		...(plugin ? { plugin: true as const } : {}),
		text,
		files,
	};
}

/** A conversation key as the harness writes one (`ConversationKey`: the decimal text of a conversation's id), else `undefined`. */
function keyOf(value: unknown): string | undefined {
	return typeof value === "string" && CONVERSATION_KEY.test(value) ? value : undefined;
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

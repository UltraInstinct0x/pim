// A conversation as the iOS app draws it: what was said, by whom, and between that the steps an agent took, one short
// line each (`steps.ts`). Tool outputs, thinking and system entries stay on the server until they are asked for. A
// widget's send (`pi.html-widgets.send`, the person's frame sent a value to the agent) is its own item: the app draws
// the widget in a card instead of the words the agent was sent. Another plugin's entries (a bot's notices, comms'
// checkpoints, a coordinator's report, a voice call's turns, a reaction) become quiet `notice` lines: plain text taken
// from the plugin's own data, never HTML.

import type { PersonId } from "@earendil-works/pi-roam/v1";
import { drawnInput, inputAuthor, inputMentions, saidParts } from "@earendil-works/pi-roam/v1/harness";
import { SEND_MAX, WidgetSend } from "@earendil-works/pi-roam/v1/html-widgets";
import type { ConversationView, EntryRecord, LiveState } from "@earendil-works/pi-roam/v1/web";
import { type ShownFile, shownFiles } from "./attachments.ts";
import {
	type ImageOptions,
	type TranscriptImage,
	imagesOfContent,
	visibleImagesOfEntry,
} from "./images.ts";
import { type Step, settle, stepsOf, tailOf } from "./steps.ts";

/** What a notice's icon stands for, as the app draws it. Unknown ones fall back to `info`. */
export type NoticeIcon = "info" | "bot" | "comms" | "report" | "voice" | "reaction" | "ask";

/** A notice's tone: `quiet` (the default) or `warning`. */
export type NoticeTone = "quiet" | "warning";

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
			/** When it was said (milliseconds), without one for a stored entry that lacks it. */
			readonly at?: number;
			/** Said by the bots plugin, not a person or an agent: the app keeps it out of the chat. */
			readonly plugin?: true;
			readonly text: string;
			readonly files: ShownFile[];
			/** Pictures said in the message itself (never its mention expansions, which are its files). */
			readonly images?: TranscriptImage[];
		}
	| {
			readonly kind: "answer";
			readonly id: string;
			readonly text: string;
			readonly at: number;
			/** Pictures in the answer's content, drawn below its words. */
			readonly images?: TranscriptImage[];
		}
	| {
			readonly kind: "steps";
			readonly id: string;
			readonly steps: Step[];
			/** Images a generate_images call produced, drawn below the steps' summary even while they are folded. */
			readonly featuredImages?: TranscriptImage[];
		}
	| {
			readonly kind: "notice";
			readonly id: string;
			readonly icon: NoticeIcon;
			/** The quiet line, plain words. */
			readonly text: string;
			/** A small heading above the line: the thread a report is of. */
			readonly title?: string;
			/** What it holds when unfolded, plain text (never HTML). */
			readonly detail?: string;
			readonly tone?: NoticeTone;
		}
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

/**
 * `entries` (oldest first) as items, read by person `me`: only `me`'s own messages are `mine`; the steps between two
 * texts are one item. `options` names the session and the machine it works on, for images `generate_images` wrote.
 */
export function itemsOf(entries: readonly EntryRecord[], me?: PersonId, options?: ImageOptions): Item[] {
	const items: Item[] = [];
	const calls = new Map<string, Step>();
	const generated = new Map<string, TranscriptImage[]>();
	for (const entry of entries) {
		if (entry.kind === WidgetSend.kind) {
			const sent = widgetOf(entry, me);
			if (sent !== undefined) {
				items.push(sent);
				continue;
			}
		}
		// Another plugin's own entry, or a routine's post: drawn from its data, not from the words the agent was sent.
		const special = noticeOf(entry) ?? routinePostOf(entry);
		if (special !== undefined) {
			items.push(special);
			continue;
		}
		const message = entry.model?.[0];
		if (message?.role === "user") {
			const input = inputOf(entry, partsOf(message.content), me);
			if (input !== undefined) items.push(input);
		} else if (message?.role === "assistant") {
			const parts = partsOf(message.content);
			const text = textOf(parts);
			const images = imagesOfContent(entry.id, 0, message.content);
			if (text !== "" || images.length > 0)
				items.push({
					kind: "answer",
					id: `${entry.id}`,
					text,
					at: message.timestamp,
					...(images.length === 0 ? {} : { images }),
				});
			const steps = stepsOf(entry);
			for (const step of steps) calls.set(step.id, step);
			if (steps.length === 0) continue;
			const last = items.at(-1);
			if (last?.kind === "steps") (last.steps as Step[]).push(...steps);
			else items.push({ kind: "steps", id: `${entry.id}-steps`, steps });
		} else settle(calls, entry, generated, options);
	}
	if (generated.size > 0) {
		for (const item of items) {
			if (item.kind !== "steps") continue;
			const featured: TranscriptImage[] = [];
			const seen = new Set<string>();
			for (const step of item.steps) {
				for (const image of generated.get(step.id) ?? []) {
					if (seen.has(image.id)) continue;
					seen.add(image.id);
					featured.push(image);
				}
			}
			if (featured.length > 0) (item as { featuredImages?: TranscriptImage[] }).featuredImages = featured;
		}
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

/** The plugin whose written inputs (a bot talking on its own) stay out of the chat: the bot has a screen of its own. */
const BOTS_PLUGIN = "howaboua.bots";

/** A routine's post in the chat: its own entry kind, its words in its data. */
const ROUTINE_POST = "howaboua.routines.post";

/** Bounds on what a notice carries, so one stored entry can never fill the app's screen or memory. */
const NOTICE_TITLE_MAX = 256;
const NOTICE_LINE_MAX = 1_000;
const NOTICE_DETAIL_MAX = 8_000;
const ROUTINE_TEXT_MAX = 100_000;
/** How much of another agent's report `reportLine` reads, and how many of its lines: only a card's one line shows. */
const REPORT_TEXT_MAX = 4_000;
const REPORT_LINES_MAX = 64;
/** How many loaded command names an `ask` notice names. */
const COMMANDS_MAX = 20;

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

/** What `entry`'s message says it was sent at (milliseconds), when it says one: a stored entry may lack it. */
function timestampOf(entry: EntryRecord): number | undefined {
	const timestamp = (entry.model?.[0] as { timestamp?: unknown } | undefined)?.timestamp;
	return typeof timestamp === "number" && Number.isFinite(timestamp) && timestamp > 0 ? timestamp : undefined;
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
function widgetOf(entry: EntryRecord, me?: PersonId): Item | undefined {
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
	const personId = person ? textOfField(author.person, NAME_MAX) : undefined;
	if (authorName === undefined || (person && personId === undefined)) return undefined;
	return {
		kind: "widget",
		id: `${entry.id}`,
		author: authorName,
		mine: person && personId !== undefined && personId === me,
		widget,
		name,
		version,
		json,
	};
}

/** A user entry as an item: `undefined` for a context's own notes (a compaction's summary, a handoff). */
function inputOf(entry: EntryRecord, parts: readonly Part[], me?: PersonId): Item | undefined {
	// A sender block a plugin wrote is stored data too: a malformed one leaves the words with no sender, never a throw.
	const author = recordOf(inputAuthor(entry));
	const drawn = drawnInput(entry);
	if (author === undefined && entry.kind !== "pi.user" && drawn === undefined) return undefined;
	// The model reads a sender block before the words and mentions' contents after them: neither was said.
	const said = author === undefined && drawn === undefined ? parts : saidParts(parts, entry);
	// Untrimmed: a mention's place counts from the start.
	const whole = said.map((part) => (part.type === "text" ? (part.text ?? "") : "")).join("");
	const { text, files } = shownFiles(whole, inputMentions(entry));
	const images = visibleImagesOfEntry(entry, 0, entry.model?.[0]?.content);
	if (text === "" && files.length === 0 && images.length === 0) return undefined;
	const name = textOfField(author?.name, NAME_MAX) ?? "";
	// Only the bots plugin's own inputs stay out: automation's scheduled prompts and every other plugin's send are
	// messages people see. Each part of the author is the stored record's until checked: a kind this version
	// doesn't know leaves the words with no kind, and a conversation key that isn't one is left out, never sent.
	const kind = typeof author?.kind === "string" && AUTHOR_KINDS.has(author.kind) ? (author.kind as AuthorKind) : undefined;
	const plugin = kind === "plugin" && author?.plugin === BOTS_PLUGIN;
	const mine = author?.kind === "person" && typeof author.person === "string" && author.person === me;
	const conversation = kind === "subagent" || kind === "conversation" ? keyOf(author?.conversation) : undefined;
	const session = kind === "agent" ? routeComponentOf(author?.session, NAME_MAX) : undefined;
	const outcome =
		kind === "subagent" && typeof author?.outcome === "string" && OUTCOMES.has(author.outcome)
			? (author.outcome as Outcome)
			: undefined;
	const at = timestampOf(entry);
	return {
		kind: "input",
		id: `${entry.id}`,
		author: name,
		mine,
		...(kind === undefined ? {} : { authorKind: kind }),
		...(conversation === undefined ? {} : { conversation }),
		...(session === undefined ? {} : { session }),
		...(outcome === undefined ? {} : { outcome }),
		...(at === undefined ? {} : { at }),
		...(plugin ? { plugin: true as const } : {}),
		text,
		files,
		...(images.length === 0 ? {} : { images }),
	};
}

/** A notice, its fields cut to the bounds every notice keeps. */
function notice(
	id: string,
	icon: NoticeIcon,
	text: string,
	extra: { title?: string | undefined; detail?: string | undefined; tone?: NoticeTone | undefined } = {},
): Item {
	const title = extra.title === undefined ? "" : clip(extra.title.trim(), NOTICE_TITLE_MAX);
	const detail = extra.detail === undefined ? "" : clip(extra.detail.trim(), NOTICE_DETAIL_MAX);
	return {
		kind: "notice",
		id,
		icon,
		text: clip(text.trim(), NOTICE_LINE_MAX),
		...(title === "" ? {} : { title }),
		...(detail === "" ? {} : { detail }),
		...(extra.tone !== undefined && extra.tone !== "quiet" ? { tone: extra.tone } : {}),
	};
}

/** `text` in at most `max` UTF-16 units, an ellipsis where it was cut, no half character before it. */
function clip(text: string, max: number): string {
	if (text.length <= max) return text;
	return `${text
		.slice(0, max - 1)
		.replace(/[\uD800-\uDBFF]$/, "")
		.trimEnd()}…`;
}

/** `entry`'s system or user message content when it is one string (the page shows some notices' content only then). */
function contentString(entry: EntryRecord): string | undefined {
	const content = (entry.model?.[0] as { content?: unknown } | undefined)?.content;
	return typeof content === "string" ? content : undefined;
}

/** Who wrote a drawn input, its name (the thread a report is of). */
function authorName(entry: EntryRecord): string | undefined {
	const author = recordOf(inputAuthor(entry));
	return typeof author?.name === "string" ? author.name : undefined;
}

/**
 * The line the coordinator's report card leads with, from the report's text (`words.ts` `lineOf` on the page). The
 * report is another agent's stored text: only its head is read and each pattern is bounded, so a long adversarial
 * report cannot stall the event loop on a quadratic match.
 */
function reportLine(text: string): string {
	let line = "";
	const head = text.length > REPORT_TEXT_MAX ? text.slice(0, REPORT_TEXT_MAX) : text;
	for (const raw of head.split("\n").slice(0, REPORT_LINES_MAX)) {
		const words = raw
			.replace(/^\s*(?:#{1,6}\s+|[-*+]\s+|\d+[.)]\s+|>\s*|```.*$)/, "")
			.replace(/!?\[([^\]]{0,500})\]\([^)]{0,2000}\)/g, "$1")
			.replace(/[*`]{1,3}(\S(?:.{0,500}?\S)?)[*`]{1,3}/g, "$1")
			.replace(/(?<![\p{L}\p{N}_])_{1,2}(\S(?:.{0,500}?\S)?)_{1,2}(?![\p{L}\p{N}_])/gu, "$1")
			.trim();
		if (!/[\p{L}\p{N}]/u.test(words)) continue;
		line = line === "" ? words : `${line} ${words}`;
		if (!line.endsWith(":")) break;
	}
	return clip(line, 200);
}

/** The comms board's notice of posts: one line of who posted where, its detail the posts' previews. */
function boardPosts(value: unknown): { line: string; detail: string } {
	const posts: { label: string; preview: string }[] = [];
	if (Array.isArray(value)) {
		for (const item of value.slice(0, 50)) {
			const post = recordOf(item);
			if (post === undefined) continue;
			if (typeof post.author !== "string" || typeof post.channel !== "string" || typeof post.preview !== "string") continue;
			posts.push({ label: `${post.author} in #${post.channel}`, preview: post.preview });
		}
	}
	const labels = [...new Set(posts.map((post) => post.label))].slice(0, 20);
	return {
		line: labels.length === 0 ? "Board update" : ["Board update", ...labels].join(" · "),
		detail: posts.map((post) => post.preview).join("\n"),
	};
}

/** The lines of a bot's chat news: who said what, bounded in count. */
function chatLines(...sources: unknown[]): string {
	const lines: string[] = [];
	for (const source of sources) {
		if (!Array.isArray(source)) continue;
		for (const item of source) {
			const line = recordOf(item);
			if (line === undefined || typeof line.who !== "string" || typeof line.text !== "string") continue;
			lines.push(`${line.who}: ${line.text}`);
			if (lines.length >= 30) return lines.join("\n");
		}
	}
	return lines.join("\n");
}

/**
 * Another plugin's entry this app draws as a quiet notice, from the plugin's own data (its `entryRenderer` on the page);
 * `undefined` for every other entry. Every value is checked: a stored entry is a trust boundary as any text is.
 */
function noticeOf(entry: EntryRecord): Item | undefined {
	const id = `${entry.id}`;
	// A drawn input keeps the plugin's data beside the harness's author mark; any other entry holds it as its data.
	const drawn = drawnInput(entry);
	const data = recordOf(drawn === undefined ? entry.data : drawn.data);
	switch (entry.kind) {
		// howaboua.bots: one quiet line for what a bot is told, not what somebody says.
		case "howaboua.bots.from-chat": {
			if (data === undefined || typeof data.name !== "string" || data.name === "") return undefined;
			const by = typeof data.by === "string" && data.by !== "" ? data.by : undefined;
			return notice(id, "bot", by === undefined ? data.name : `${by} tagged me in ${data.name}`, {
				detail: chatLines(data.before, data.lines),
			});
		}
		case "howaboua.bots.rest": {
			if (data === undefined || (data.reason !== "quiet" && data.reason !== "full")) return undefined;
			return notice(
				id,
				"bot",
				data.reason === "quiet"
					? "Nobody around. It takes some time for itself and starts fresh."
					: "A lot was said. It writes itself a note and starts fresh.",
			);
		}
		case "howaboua.bots.wake-up":
			return notice(id, "bot", "Everybody has left, so it looks for something to do");
		case "howaboua.bots.job": {
			// Going on with it is no news; the page draws a job's turn only when it says why.
			if (data === undefined || typeof data.title !== "string" || typeof data.why !== "string" || data.why === "") return undefined;
			return notice(id, "bot", `Working on: ${data.title}`);
		}
		case "howaboua.bots.told": {
			if (data === undefined || typeof data.name !== "string" || data.name === "") return undefined;
			if (data.line === "made") return notice(id, "bot", `${data.name} is here now`);
			if (data.line === "declined") return notice(id, "bot", `No bot called ${data.name}`);
			return undefined;
		}
		case "howaboua.bots.reaction": {
			if (data === undefined || typeof data.name !== "string" || typeof data.emoji !== "string") return undefined;
			const line = `${data.name} ${data.emoji}`.trim();
			return line === "" ? undefined : notice(id, "bot", line);
		}
		// howaboua.comms and the context plugin: checkpoints, context windows and board notices.
		case "howaboua.comms.context-window": {
			if (data === undefined || typeof data.number !== "number" || !Number.isInteger(data.number) || data.number <= 1) return undefined;
			return notice(id, "comms", `Context window ${data.number} · Notes and history`, { detail: contentString(entry) });
		}
		case "howaboua.context.advisory":
			return notice(id, "comms", "Checkpoint reminder", { detail: contentString(entry) });
		case "howaboua.context.checkpoint-request": {
			const instructions = typeof data?.instructions === "string" ? data.instructions.trim() : "";
			return notice(id, "comms", ["Saving notes before compacting", instructions].filter((part) => part !== "").join(" · "));
		}
		case "howaboua.agents.board.notice": {
			const { line, detail } = boardPosts(data?.posts);
			return notice(id, "comms", line, { detail });
		}
		case "howaboua.agents.board.wake": {
			const { line, detail } = boardPosts(data?.posts);
			return notice(id, "comms", line, { detail });
		}
		// badlogic.coordinator: a thread's report, under the thread's name.
		case "badlogic.coordinator.report": {
			if (data === undefined) return undefined;
			const outcome = typeof data.outcome === "string" ? data.outcome : "";
			const text = typeof data.text === "string" ? data.text : "";
			const line =
				outcome === "failed"
					? "It failed."
					: outcome === "missed"
						? "Something happened here unseen. The coordinator reads up on it."
						: reportLine(text) || "Done, without a word.";
			return notice(id, "report", line, {
				title: authorName(entry),
				detail: text,
				...(outcome === "failed" ? { tone: "warning" as const } : {}),
			});
		}
		// howaboua.live-voice: a call's life and what was said on it.
		case "howaboua.live-voice.call": {
			if (data === undefined || typeof data.name !== "string" || data.name === "") return undefined;
			const line =
				data.state === "ended"
					? `${data.name}’s voice call ended`
					: typeof data.from === "string" && data.from !== ""
						? `${data.name} was passed here from ${data.from}`
						: `${data.name} started a voice call`;
			return notice(id, "voice", line);
		}
		case "howaboua.live-voice.turn": {
			if (data === undefined || typeof data.text !== "string" || data.text.trim() === "") return undefined;
			if (data.role === "user") {
				if (typeof data.name !== "string" || data.name === "") return undefined;
				return notice(id, "voice", `${data.name}, on the call: ${data.text}`);
			}
			return notice(id, "voice", `Voice: ${data.text}`);
		}
		case "howaboua.live-voice.request":
			return data === undefined ? undefined : notice(id, "voice", "Asked by voice", { detail: typeof data.text === "string" ? data.text : undefined });
		// howaboua.reactions: the short line of a delivered reaction; a delivery's own record is never drawn.
		case "howaboua.reactions.immediate": {
			if (data === undefined) return undefined;
			if (typeof data.shown === "string" && data.shown.trim() !== "") return notice(id, "reaction", data.shown);
			if (typeof data.content !== "string") return undefined;
			const at = data.content.lastIndexOf(": ");
			const shown = (at < 0 ? data.content : data.content.slice(at + 2)).trim();
			return shown === "" ? undefined : notice(id, "reaction", shown);
		}
		// howaboua.ask: which commands' instructions were loaded.
		case "howaboua.ask.command-instructions": {
			const commands = Array.isArray(data?.commands)
				? data.commands
						.slice(0, COMMANDS_MAX)
						.flatMap((name) => (typeof name === "string" && name !== "" ? [`/${name}`] : []))
				: [];
			return commands.length === 0 ? undefined : notice(id, "ask", `Loaded instructions for ${commands.join(", ")}`);
		}
	}
	return undefined;
}

/** A routine's post in the chat: its own name and words from the entry's data, as the page's post shows them. */
function routinePostOf(entry: EntryRecord): Item | undefined {
	if (entry.kind !== ROUTINE_POST) return undefined;
	const data = recordOf(entry.data);
	if (data === undefined || typeof data.text !== "string" || data.text.trim() === "") return undefined;
	// Without a name of its own, the post is named as the schedule it came from.
	const name = typeof data.name === "string" && data.name !== "" ? data.name : "Schedule";
	return {
		kind: "input",
		id: `${entry.id}`,
		author: clip(name, NAME_MAX),
		mine: false,
		text: clip(data.text, ROUTINE_TEXT_MAX),
		files: [],
	};
}

/** A conversation key as the harness writes one (ConversationKey: the decimal text of a conversation's id), else undefined. */
function keyOf(value: unknown): string | undefined {
	return typeof value === "string" && CONVERSATION_KEY.test(value) ? value : undefined;
}

function partsOf(content: unknown): readonly Part[] {
	if (typeof content === "string") return [{ type: "text", text: content }];
	return Array.isArray(content) ? (content as readonly Part[]) : [];
}

/** The words of a message's parts (images are drawn on their own, never as a placeholder in the words). */
function textOf(parts: readonly Part[]): string {
	return parts
		.map((part) => (part.type === "text" ? (part.text ?? "") : ""))
		.join("")
		.trim();
}

// The steps of an agent's work as the iOS app draws them: each tool call in one line of plain words, and, for one that
// is tapped, what went in and came out. The lines travel with the transcript, the rest only when asked for.

import type { EntryRecord, LiveState } from "@earendil-works/pi-roam/v1/web";

/** What a call did, for its icon: other tools are `other`. */
export type StepKind = "command" | "search" | "read" | "edit" | "write" | "script" | "web" | "other";

/** One call. `verb` and `object` make its line ("Edited", "garden.css"); `added` and `removed` an edit's lines. */
export type Step = {
	readonly id: string;
	/** The entry that made the call: where its details are read. */
	readonly entry: number;
	readonly tool: string;
	readonly detail: string;
	readonly kind: StepKind;
	readonly verb: string;
	readonly object: string;
	state: "running" | "done" | "failed";
	added?: number;
	removed?: number;
};

/** A call whole, each text cut at `TEXT_MAX`. `diff`: what an edit changed. */
export type StepDetail = {
	readonly input: string;
	readonly output: string;
	readonly diff: string;
	readonly failed: boolean;
	readonly cut: boolean;
};

const OBJECT_MAX = 160;
const TEXT_MAX = 40_000;
const TAIL_MAX = 400;

type Args = Readonly<Record<string, unknown>>;
type Part = { readonly type: string; readonly text?: string; readonly id?: string; readonly name?: string; readonly arguments?: unknown };
type Result = { readonly toolCallId?: string; readonly isError?: boolean; readonly content?: unknown; readonly details?: unknown };

/** Commands that search read as a search, as on Pi's page. */
const SEARCH = /^\s*(rg|grep|egrep|fgrep|find|fd|ag|ack)(\s|$)/;

/** The calls of assistant entry `entry`, under way until their results come (`settle`). */
export function stepsOf(entry: EntryRecord): Step[] {
	return partsOf(entry.model?.[0]?.content).flatMap((part) => {
		if (part.type !== "toolCall") return [];
		const tool = part.name ?? "tool";
		const args = argsOf(part.arguments);
		const words = wordsOf(tool, args);
		return [{ id: part.id ?? `${entry.id}`, entry: entry.id, tool, detail: words.object, state: "running" as const, ...words }];
	});
}

/** Settles the step a tool result entry answers, among `steps`. */
export function settle(steps: ReadonlyMap<string, Step>, entry: EntryRecord): void {
	const result = entry.model?.[0] as Result | undefined;
	const step = result?.toolCallId === undefined ? undefined : steps.get(result.toolCallId);
	if (step === undefined) return;
	step.state = result!.isError === true ? "failed" : "done";
	const diff = diffOf(result!);
	if (diff === "") return;
	const lines = diff.split("\n");
	step.added = lines.filter((line) => line.startsWith("+")).length;
	step.removed = lines.filter((line) => line.startsWith("-")).length;
}

/** The last lines the tools under way have printed (`""`: none). */
export function tailOf(live: LiveState | undefined): string {
	const printed = (live?.tools ?? []).findLast((slot) => slot.status !== "done" && slot.output)?.output ?? "";
	return printed.trimEnd().slice(-TAIL_MAX).split("\n").slice(-4).join("\n");
}

/** Call `id` whole, from the entry that made it and the ones after it. */
export function detailOf(entries: readonly EntryRecord[], id: string): StepDetail | undefined {
	const call = entries.flatMap((entry) => [...partsOf(entry.model?.[0]?.content)]).find((part) => part.type === "toolCall" && part.id === id);
	if (call === undefined) return undefined;
	const result = entries.map((entry) => entry.model?.[0] as Result | undefined).find((it) => it?.toolCallId === id);
	const args = argsOf(call.arguments);
	const named = ["command", "code", "content"].map((name) => args[name]).find((it) => typeof it === "string") as string | undefined;
	const input = named ?? (Object.keys(args).length === 0 ? "" : JSON.stringify(args, null, 2));
	const output = partsOf(result?.content).map((part) => (part.type === "text" ? (part.text ?? "") : "[picture]")).join("\n");
	const diff = result === undefined ? "" : diffOf(result);
	const cut = [input, output, diff].some((text) => text.length > TEXT_MAX);
	const short = (text: string) => text.slice(0, TEXT_MAX);
	return { input: short(input), output: short(output), diff: short(diff), failed: result?.isError === true, cut };
}

/** A call in words, as Pi's page says it. */
function wordsOf(tool: string, args: Args): { kind: StepKind; verb: string; object: string } {
	const path = firstText(args, ["path", "file_path", "file"]);
	const file = path === "" ? "a file" : (path.split(/[/\\]/).findLast((part) => part !== "") ?? path);
	const command = line(firstText(args, ["command"]));
	switch (tool) {
		case "bash":
			return SEARCH.test(command) ? { kind: "search", verb: "Searched", object: command } : { kind: "command", verb: "Ran", object: command };
		case "read":
			return { kind: "read", verb: "Read", object: file };
		case "edit":
			return { kind: "edit", verb: "Edited", object: file };
		case "write":
			return { kind: "write", verb: "Wrote", object: file };
		case "codemode":
			return { kind: "script", verb: "Ran a script", object: scriptWords(firstText(args, ["code"])) };
	}
	const query = line(firstText(args, ["query", "url", "q"]));
	if (/search|fetch|web/i.test(tool)) return { kind: "web", verb: "Looked up", object: query };
	const name = tool.replaceAll(/_+/g, " ").trim();
	return { kind: "other", verb: `Used ${name}`, object: query || line(firstText(args, Object.keys(args))) };
}

/** What a script is about: its first comment, else the tools it calls. */
function scriptWords(code: string): string {
	const comment = /^\s*\/\/\s*(?!@options)(.+)$/m.exec(code)?.[1];
	if (comment !== undefined) return line(comment);
	const called = [...code.matchAll(/tools\.(\w+)/g)].map((match) => match[1]!.split("__").filter((part) => part !== "" && part !== "pi" && part !== "tools").slice(-2).join(" "));
	return line([...new Set(called)].join(", ").replaceAll("_", " "));
}

function firstText(args: Args, names: readonly string[]): string {
	return names.map((name) => args[name]).find((it): it is string => typeof it === "string" && it !== "") ?? "";
}

/** The first line of `text`, cut for a phone. */
function line(text: string): string {
	const first = text.trim().split("\n", 1)[0] ?? "";
	return first.length > OBJECT_MAX ? `${first.slice(0, OBJECT_MAX - 1)}…` : first;
}

/** An edit's change as its tool shows it: numbered lines, `+` and `-` first. */
function diffOf({ details }: Result): string {
	const diff = typeof details === "object" && details !== null ? (details as { diff?: unknown }).diff : undefined;
	return typeof diff === "string" ? diff : "";
}

function argsOf(value: unknown): Args {
	return typeof value === "object" && value !== null ? (value as Args) : {};
}

function partsOf(content: unknown): readonly Part[] {
	return Array.isArray(content) ? (content as readonly Part[]) : [];
}

// Images in the iOS app's transcript: typed references only, never raw bytes or base64. An image is either a committed
// entry's image part (asked of Pim's binary route, which checks the part is displayable in that exact entry and reads
// its bytes through AgentConversation.image as the caller) or a Pi file on the session's machine under the session's
// uploads folder (read through Pi's files download route, with Files' own checks as the authority). Every stored field
// is a trust boundary: a malformed image is dropped on its own, never failing the item around it.

import { createHash } from "node:crypto";
import {
	drawnInput,
	inputAuthor,
	inputChat,
	inputMentions,
} from "@earendil-works/pi-roam/v1/harness";
import type { EntryRecord } from "@earendil-works/pi-roam/v1/web";

/** The raster image types the app shows (never HTML, SVG or another executable type). */
export const IMAGE_MIMES: ReadonlySet<string> = new Set(["image/png", "image/jpeg", "image/webp", "image/gif"]);

/** Bounds on what one image entry carries, so stored data can't fill the app's screen. */
export const IMAGE_ID_MAX = 80;
export const IMAGE_NAME_MAX = 200;
export const IMAGE_ALT_MAX = 300;
export const IMAGES_MAX = 24;
const PATH_MAX = 4096;

/** Where an image's bytes are: an entry's image part, or a file under the session's uploads folder on its machine. */
export type TranscriptImageSource =
	| { readonly kind: "entry"; readonly entry: number; readonly message: number; readonly part: number }
	| { readonly kind: "file"; readonly machine: string; readonly path: string };

/** One picture the app may load: a stable id, its MIME type, optional layout data, and its typed source. */
export type TranscriptImage = {
	readonly id: string;
	readonly mime: string;
	readonly width?: number;
	readonly height?: number;
	readonly name?: string;
	readonly alt?: string;
	readonly source: TranscriptImageSource;
};

/** What resolving generated files needs: the session whose uploads folder holds them and the machine it works on. */
export type ImageOptions = { readonly session?: string; readonly machine?: string };

/** The model tools' generate tool, as agents call it in code mode (and as a direct result). */
export const GENERATE_TOOL = "pi__model_tools__tools__generate_images";

/** Durable's code mode tool name. */
export const CODEMODE_TOOL = "codemode";

export function isImageMime(value: unknown): value is string {
	return typeof value === "string" && IMAGE_MIMES.has(value);
}

function recordOf(value: unknown): Record<string, unknown> | undefined {
	return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
}

function positiveInt(value: unknown, max = 100_000): number | undefined {
	return typeof value === "number" && Number.isSafeInteger(value) && value > 0 && value <= max ? value : undefined;
}

function routeComponentOf(value: unknown, max: number): string | undefined {
	if (typeof value !== "string" || value === "" || value.length > max) return undefined;
	if (value === "." || value === ".." || /[/\\]/.test(value) || /[\u0000-\u001f]/.test(value)) return undefined;
	return value;
}

function clip(text: string, max: number): string {
	if (text.length <= max) return text;
	return `${text.slice(0, max - 1).replace(/[\uD800-\uDBFF]$/, "").trimEnd()}…`;
}

/** The content of message `message` as a list of parts (empty for a string or a non-array). */
export function partsArray(content: unknown): readonly unknown[] {
	return Array.isArray(content) ? content : [];
}

/** Indices `0..count - 1`. */
export function allIndices(count: number): number[] {
	return Array.from({ length: count }, (_, index) => index);
}

/** An image part of `entry`'s message `message`, checked: its ref must name exactly this entry, message and part. */
export function imageFromPart(entryId: number, message: number, part: number, value: unknown): TranscriptImage | undefined {
	const object = recordOf(value);
	if (object === undefined || object.type !== "image" || !isImageMime(object.mimeType)) return undefined;
	if (!Number.isSafeInteger(entryId) || entryId < 1 || message < 0 || part < 0) return undefined;
	const ref = recordOf(object.ref);
	if (
		ref === undefined ||
		ref.kind !== "entry" ||
		ref.entry !== entryId ||
		ref.message !== message ||
		ref.part !== part
	)
		return undefined;
	const width = positiveInt(object.width);
	const height = positiveInt(object.height);
	return {
		id: `e-${entryId}-${message}-${part}`,
		mime: object.mimeType,
		...(width === undefined ? {} : { width }),
		...(height === undefined ? {} : { height }),
		source: { kind: "entry", entry: entryId, message, part },
	};
}

/** The images among `parts` at `indices`, each checked on its own; capped so one message can't carry an endless row. */
export function imagesOfParts(
	entryId: number,
	message: number,
	parts: readonly unknown[],
	indices: Iterable<number>,
): TranscriptImage[] {
	const images: TranscriptImage[] = [];
	for (const index of indices) {
		if (images.length >= IMAGES_MAX) break;
		const image = imageFromPart(entryId, message, index, parts[index]);
		if (image !== undefined) images.push(image);
	}
	return images;
}

/** The images in an assistant message's or a tool result's content (all its image parts). */
export function imagesOfContent(entryId: number, message: number, content: unknown): TranscriptImage[] {
	const parts = partsArray(content);
	return imagesOfParts(entryId, message, parts, allIndices(parts.length));
}

/**
 * The range of input `entry`'s parts that were actually said (not the sender block or chat digest before them, and not
 * the mentions' expansion blocks after them): by position, as `saidParts` reads it. `undefined` for an entry that is
 * no visible input or whose stored positions are malformed (so nothing hidden is ever exposed by index).
 */
export function visiblePartRange(entry: EntryRecord, count: number): { readonly start: number; readonly end: number } | undefined {
	const author = inputAuthor(entry);
	const drawn = drawnInput(entry);
	if (author === undefined && drawn === undefined) {
		// A `pi.user` entry is plain words; every other entry without a sender is not a shown input.
		return entry.kind === "pi.user" ? { start: 0, end: count } : undefined;
	}
	let expansions = 0;
	for (const mention of inputMentions(entry)) expansions += mention.blocks;
	const first = inputChat(entry) === undefined ? 1 : 2;
	const last = count - expansions;
	if (first < 0 || last < first || last > count) return undefined;
	return { start: first, end: last };
}

/** The images among the visible parts of input `entry`'s user message (never its hidden mention expansions). */
export function visibleImagesOfEntry(entry: EntryRecord, message: number, content: unknown): TranscriptImage[] {
	const parts = partsArray(content);
	const range = visiblePartRange(entry, parts.length);
	if (range === undefined) return [];
	return imagesOfParts(entry.id, message, parts, allIndices(range.end - range.start).map((at) => range.start + at));
}

/** A file name's base component from either system's path spelling. */
function baseNameOf(path: string): string {
	const segments = path.split(/[\\/]+/).filter((segment) => segment !== "");
	return segments.at(-1) ?? "";
}

function mimeFromPath(path: string): string | undefined {
	const extension = baseNameOf(path).split(".").at(-1)?.toLowerCase();
	switch (extension) {
		case "png":
			return "image/png";
		case "jpg":
		case "jpeg":
			return "image/jpeg";
		case "webp":
			return "image/webp";
		case "gif":
			return "image/gif";
	}
	return undefined;
}

/**
 * Whether `path` is a file in session `session`'s own folder directly below an uploads folder: the one place
 * `generate_images` writes its pictures (`<uploads>/<session>/<file>`, a single file segment). No dot segments,
 * no traversal, no nested folders.
 */
export function scopedUploadPath(path: string, session: string): boolean {
	if (path === "" || path.length > PATH_MAX || path.includes("\u0000") || session === "") return false;
	const raw = path.split(/[\\/]+/).filter((segment) => segment !== "");
	if (raw.some((segment) => segment === "." || segment === "..")) return false;
	const at = raw.lastIndexOf("uploads");
	return at >= 0 && raw.length === at + 3 && raw[at + 1] === session;
}

type SavedCandidate = { readonly path: string; readonly mimeType?: string };

/** The `{ path, mimeType? }` images of a stored list (`subject.images`, a direct result's `images`). */
function savedCandidatesFromList(value: unknown): SavedCandidate[] {
	if (!Array.isArray(value)) return [];
	const candidates: SavedCandidate[] = [];
	for (const item of value.slice(0, IMAGES_MAX * 2)) {
		const object = recordOf(item);
		if (object === undefined || typeof object.path !== "string" || object.path === "") continue;
		const mimeType = typeof object.mimeType === "string" ? object.mimeType : undefined;
		candidates.push({ path: object.path, ...(mimeType === undefined ? {} : { mimeType }) });
	}
	return candidates;
}

/**
 * The saved image paths a settled `generate_images` call recorded. Only the known tool call's own data is read: the
 * settled `details.calls[].subject.images` of a script (the whole images list, never its console output), or a direct
 * `generate_images` result's details and its answer JSON. Missing `mimeType` is a legacy path-only record: its known
 * extension names its type when the path is in the session's uploads folder.
 */
export function generatedSavedCandidates(entry: EntryRecord, toolName: string): SavedCandidate[] {
	const message = entry.model?.[0] as { readonly content?: unknown; readonly details?: unknown } | undefined;
	if (message === undefined) return [];
	if (toolName === CODEMODE_TOOL) {
		const details = recordOf(message.details);
		const calls = Array.isArray(details?.calls) ? details.calls : [];
		const out: SavedCandidate[] = [];
		for (const raw of calls.slice(0, 100)) {
			const call = recordOf(raw);
			if (call?.name !== GENERATE_TOOL || call.status !== "ok") continue;
			const subject = recordOf(call.subject);
			out.push(...savedCandidatesFromList(subject?.images));
		}
		return out;
	}
	if (toolName === GENERATE_TOOL) {
		const out: SavedCandidate[] = [];
		const details = recordOf(message.details);
		out.push(...savedCandidatesFromList(details?.images));
		out.push(...savedCandidatesFromList(recordOf(details?.structuredOutput)?.images));
		for (const part of partsArray(message.content)) {
			const object = recordOf(part);
			if (object?.type !== "text" || typeof object.text !== "string" || object.text.length > 200_000) continue;
			try {
				const answer = recordOf(JSON.parse(object.text) as unknown);
				out.push(...savedCandidatesFromList(answer?.images));
			} catch {
				// Another output line, not the answer as JSON.
			}
		}
		return out;
	}
	return [];
}

function fileImageOf(candidate: SavedCandidate, options: ImageOptions | undefined): TranscriptImage | undefined {
	if (options?.session === undefined || options.machine === undefined) return undefined;
	if (candidate.path.length === 0 || candidate.path.length > PATH_MAX || candidate.path.includes("\u0000")) return undefined;
	let mime: string | undefined;
	if (candidate.mimeType !== undefined) {
		if (!isImageMime(candidate.mimeType)) return undefined;
		mime = candidate.mimeType;
	} else {
		mime = mimeFromPath(candidate.path);
	}
	if (mime === undefined) return undefined;
	if (!scopedUploadPath(candidate.path, options.session)) return undefined;
	const machine = routeComponentOf(options.machine, 200);
	if (machine === undefined) return undefined;
	const name = baseNameOf(candidate.path);
	if (name === "") return undefined;
	const id = `f-${createHash("sha1").update(`${machine}\n${candidate.path}`).digest("base64url").slice(0, 22)}`;
	return {
		id,
		mime,
		name: clip(name, IMAGE_NAME_MAX),
		source: { kind: "file", machine, path: candidate.path },
	};
}

/** The images a settled `generate_images` call produced, as the steps item features them (saved files first). */
export function generatedImagesOf(
	entry: EntryRecord,
	toolName: string,
	options: ImageOptions | undefined,
): TranscriptImage[] {
	if (toolName !== CODEMODE_TOOL && toolName !== GENERATE_TOOL) return [];
	const candidates = generatedSavedCandidates(entry, toolName);
	const images: TranscriptImage[] = [];
	const seen = new Set<string>();
	for (const candidate of candidates) {
		const image = fileImageOf(candidate, options);
		if (image !== undefined && !seen.has(image.id)) {
			seen.add(image.id);
			images.push(image);
			if (images.length >= IMAGES_MAX) return images;
		}
	}
	if (images.length === 0 && (toolName === GENERATE_TOOL || candidates.length > 0)) {
		// No saved file can be addressed (none recorded for a direct call, a malformed record, or no machine to read
		// the file from): the result's own image blocks still show what it produced. A script that never called
		// generate_images keeps its image blocks ordinary, shown in the step's detail.
		for (const image of imagesOfContent(entry.id, 0, (entry.model?.[0] as { content?: unknown } | undefined)?.content)) {
			if (!seen.has(image.id)) {
				seen.add(image.id);
				images.push(image);
			}
		}
	}
	return images;
}

/** Whether any entry records generated image files (so the session's machine is worth looking up). */
export function hasGeneratedImageRecords(entries: readonly EntryRecord[]): boolean {
	for (const entry of entries) {
		const message = entry.model?.[0] as { readonly role?: unknown; readonly toolName?: unknown } | undefined;
		if (message?.role !== "toolResult" || typeof message.toolName !== "string") continue;
		if (message.toolName !== CODEMODE_TOOL && message.toolName !== GENERATE_TOOL) continue;
		if (generatedSavedCandidates(entry, message.toolName).length > 0) return true;
	}
	return false;
}

/** A tool result's ordinary pictures (shown opened in the step's detail). Generated pictures aren't repeated there. */
export function ordinaryResultImages(entry: EntryRecord, toolName: string): TranscriptImage[] {
	// A generate_images call's pictures are featured on the steps item, whether saved files or the raw blocks it falls
	// back to when no file can be addressed; they stay out of the step's detail so none is shown twice.
	if (generatedImagesOf(entry, toolName, undefined).length > 0) return [];
	return imagesOfContent(entry.id, 0, (entry.model?.[0] as { content?: unknown } | undefined)?.content);
}

/**
 * The displayable image parts of exactly `entry`, as the binary route validates them: an assistant message's, a tool
 * result's (its raw image blocks stay askable: when a saved generated file can't be addressed for lack of a machine,
 * the steps item falls back to showing them), or an input's visible said parts only (never its hidden mention
 * expansions). Every part must carry a ref naming exactly this entry, message and part.
 */
export function displayableEntryImages(entry: EntryRecord): TranscriptImage[] {
	const message = entry.model?.[0] as
		| { readonly role?: unknown; readonly content?: unknown; readonly toolName?: unknown }
		| undefined;
	if (message === undefined) return [];
	const parts = partsArray(message.content);
	if (message.role === "assistant") return imagesOfParts(entry.id, 0, parts, allIndices(parts.length));
	if (message.role === "toolResult") {
		return imagesOfParts(entry.id, 0, parts, allIndices(parts.length));
	}
	if (message.role === "user") {
		const range = visiblePartRange(entry, parts.length);
		if (range === undefined) return [];
		return imagesOfParts(entry.id, 0, parts, allIndices(range.end - range.start).map((at) => range.start + at));
	}
	return [];
}

/** The alt of image `index` of `count` when the plugin names one (the app falls back to its own label). */
export function altOf(image: TranscriptImage, _index: number, _count: number): string | undefined {
	return image.alt;
}

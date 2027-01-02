// Session widget sources: what a session widget (an `pi.html-widgets` widget) declares for the iOS Home Screen.
//
// A widget becomes a source (is "iOS-eligible") when its shared state carries a manifest under `state.pim.manifest`
// (Plan B; `state.pim` itself is accepted when it has `schema` and `view`). The manifest is inert JSON: a title, the
// widget families it supports, an optional path to the data inside the widget's state, and a Genui tree whose value
// places are `{"$":"path"}` bindings. The plugin resolves the bindings here, on the server, so the phone receives only
// the resolved Genui JSON: never the widget's HTML, never the rest of its state, never a token.
//
// The resolved spec is a GenuiWidget v2 widget spec (genui-swift 0.4.0): `view` may hold `background` (colour,
// gradient or image), `containerBackground` and per-family `views` as well as `items`, and a manifest may put the same
// three keys at its top level (they are merged into the resolved spec when `view` does not set them).
//
// Rendering mode: by default a source is drawn on the Home Screen as a snapshot of the widget's HTML at the family's
// size (`mode: "snapshot"`, rendered by the app), so it looks exactly like the HTML widget; a manifest may set
// `"mode": "native"` to opt out and keep the resolved Genui spec drawn by the widget extension instead.
//
// Security bounds: the manifest's view with its v2 fields is at most 32 KiB and 12 levels deep; the resolved JSON is
// at most 64 KiB, 200 nodes; every scalar binding is copied alone (a missing path or a null/object/array value drops
// the field, except a spark's numeric series: a bounded array of 2–30 numbers); and a source's catalog is bounded
// (40 sessions scanned, 30 sources returned, `?ids=` at most 30).

import {
	type Ctx,
	forbidden,
	isChordError,
	type JsonValue,
	type PiRoamPrincipal,
	reportError,
	ThingsList,
	until,
	type WorkspaceId,
	Workspace,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { type WidgetId, WidgetKind } from "@earendil-works/pi-roam/v1/html-widgets";
import { home } from "./sessions.ts";

type Caller = Ctx<PiRoamPrincipal>;

export const MANIFEST_MAX = 32 * 1024;
export const VIEW_MAX = 64 * 1024;
export const VIEW_DEPTH_MAX = 12;
export const VIEW_NODES_MAX = 200;
export const TITLE_MAX = 80;
export const FAMILIES = ["small", "medium", "large"] as const;
export const DEFAULT_FAMILIES = ["small", "medium"];
export const SOURCES_SESSIONS_MAX = 40;
export const SOURCES_MAX = 30;
export const SOURCE_IDS_MAX = 30;
export const MODES = ["snapshot", "native"] as const;
export type SourceMode = (typeof MODES)[number];

/** A parsed, valid manifest (Plan B, from the widget's state). */
export type Manifest = {
	readonly schema: 1;
	readonly title: string;
	readonly families: string[];
	readonly mode: SourceMode;
	readonly state?: string;
	readonly view: JsonValue;
	// v2 (GenuiWidget 0.4.0): the widget schema's background, per-family views and container-background flag. A
	// manifest may carry them at its top level or inside its `view` (both pass through to the resolved spec).
	readonly background?: JsonValue;
	readonly views?: JsonValue;
	readonly containerBackground?: boolean;
};

/** One session widget as a Home Screen source: resolved Genui JSON and what the picker and widget need. */
export type WidgetSource = {
	readonly id: string;
	readonly session: string;
	readonly sessionName: string;
	readonly name: string;
	readonly title: string;
	readonly families: string[];
	readonly mode: SourceMode;
	readonly version: number;
	readonly revision: number;
	readonly spec: JsonValue;
	readonly updatedAt: number;
};

function isRecord(value: unknown): value is Record<string, unknown> {
	return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isJsonScalar(value: unknown): value is string | number | boolean {
	return typeof value === "string" || typeof value === "boolean" || (typeof value === "number" && Number.isFinite(value));
}

const UNSAFE_KEYS = new Set(["__proto__", "constructor", "prototype"]);
const PATH_PART = /^[A-Za-z0-9_-]+$/;
const ARRAY_INDEX = /^(0|[1-9][0-9]*)$/;

/** A path's parts (`[A-Za-z0-9_-]+`, dot separated, at most 200 characters), or undefined when malformed. */
export function pathParts(path: string): string[] | undefined {
	if (path.length === 0 || path.length > 200) return undefined;
	const parts = path.split(".");
	if (parts.some((part) => part.length === 0 || !PATH_PART.test(part))) return undefined;
	return parts;
}

/** `root` at `parts`: plain object keys and array indexes only; missing, unsafe or non-container steps: undefined. */
function lookupPath(root: unknown, parts: readonly string[]): unknown {
	let current = root;
	for (const part of parts) {
		if (Array.isArray(current)) {
			if (!ARRAY_INDEX.test(part)) return undefined;
			const index = Number(part);
			if (!Number.isSafeInteger(index) || index < 0 || index >= current.length) return undefined;
			current = current[index];
		} else if (isRecord(current)) {
			if (UNSAFE_KEYS.has(part) || !Object.prototype.hasOwnProperty.call(current, part)) return undefined;
			current = current[part];
		} else {
			return undefined;
		}
	}
	return current;
}

/** Container depth: a scalar is 0, an object or array 1 plus its deepest child. */
function valueDepth(value: unknown): number {
	if (Array.isArray(value)) return 1 + value.reduce((max: number, item) => Math.max(max, valueDepth(item)), 0);
	if (isRecord(value)) return 1 + Object.values(value).reduce((max: number, item) => Math.max(max, valueDepth(item)), 0);
	return 0;
}

function charLength(text: string): number {
	return [...text].length;
}

function bytesOf(value: unknown): number {
	return Buffer.byteLength(JSON.stringify(value), "utf8");
}

/**
 * The manifest in `state`: `state.pim.manifest`, or `state.pim` itself when it is shaped like one (the design's
 * Plan B form). Returns the unvalidated candidate; `manifestOf` checks it.
 */
function manifestCandidate(state: unknown): unknown {
	if (!isRecord(state)) return undefined;
	const pim = state.pim;
	if (!isRecord(pim)) return undefined;
	if (Object.prototype.hasOwnProperty.call(pim, "manifest")) return pim.manifest;
	if (Object.prototype.hasOwnProperty.call(pim, "schema") && Object.prototype.hasOwnProperty.call(pim, "view")) return pim;
	return undefined;
}

/** A manifest candidate checked against schema 1: title, families, state path and view bounds. */
export function parseManifest(raw: unknown): Manifest | undefined {
	if (!isRecord(raw)) return undefined;
	if (raw.schema !== 1) return undefined;

	if (typeof raw.title !== "string") return undefined;
	const title = raw.title.trim();
	if (charLength(title) < 1 || charLength(title) > TITLE_MAX) return undefined;

	let families: string[] = [...DEFAULT_FAMILIES];
	if (raw.families !== undefined) {
		if (!Array.isArray(raw.families) || raw.families.length === 0 || raw.families.length > FAMILIES.length) return undefined;
		const seen = new Set<string>();
		for (const family of raw.families) {
			if (typeof family !== "string" || !(FAMILIES as readonly string[]).includes(family)) return undefined;
			seen.add(family);
		}
		families = [...seen];
	}

	let mode: SourceMode = "snapshot";
	if (raw.mode !== undefined) {
		if (typeof raw.mode !== "string" || !(MODES as readonly string[]).includes(raw.mode)) return undefined;
		mode = raw.mode as SourceMode;
	}

	let statePath: string | undefined;
	if (raw.state !== undefined) {
		if (typeof raw.state !== "string" || pathParts(raw.state) === undefined) return undefined;
		statePath = raw.state;
	}

	if (raw.view === undefined || raw.view === null || typeof raw.view !== "object") return undefined;
	if (valueDepth(raw.view) > VIEW_DEPTH_MAX) return undefined;

	// v2 extras: a solid colour or a background object (gradient/image), per-family views, and the container flag.
	let background: JsonValue | undefined;
	if (raw.background !== undefined) {
		if (typeof raw.background === "string") {
			background = raw.background;
		} else if (isRecord(raw.background)) {
			if (valueDepth(raw.background) > VIEW_DEPTH_MAX) return undefined;
			background = raw.background as JsonValue;
		} else {
			return undefined;
		}
	}
	let views: JsonValue | undefined;
	if (raw.views !== undefined) {
		if (!isRecord(raw.views) || valueDepth(raw.views) > VIEW_DEPTH_MAX) return undefined;
		views = raw.views as JsonValue;
	}
	const containerBackground = raw.containerBackground ?? raw.container_background;
	if (containerBackground !== undefined && typeof containerBackground !== "boolean") return undefined;
	if (
		bytesOf({
			view: raw.view,
			...(background === undefined ? {} : { background }),
			...(views === undefined ? {} : { views }),
		}) > MANIFEST_MAX
	) {
		return undefined;
	}

	return {
		schema: 1,
		title,
		families,
		mode,
		...(statePath === undefined ? {} : { state: statePath }),
		view: raw.view as JsonValue,
		...(background === undefined ? {} : { background }),
		...(views === undefined ? {} : { views }),
		...(containerBackground === undefined ? {} : { containerBackground: containerBackground as boolean }),
	};
}

/** The valid manifest in a widget's state, if it has one (Plan B: `state.pim.manifest`). */
export function manifestOf(state: unknown): Manifest | undefined {
	return parseManifest(manifestCandidate(state));
}

/** The same read under the design's Plan B name: the manifest a widget declares in its state. */
export const readManifest = manifestOf;

/** The valid manifest JSON text in a widget's state, if it has one. */
export function manifestTextOf(state: unknown): string | undefined {
	const manifest = manifestOf(state);
	return manifest === undefined ? undefined : JSON.stringify(manifest);
}

/** A number as text fields show it: integers plainly, fractions in a short form. */
function shortNumber(value: number): string {
	if (Number.isInteger(value)) return String(value);
	const text = String(value);
	if (text.length <= 16) return text;
	return String(Number(value.toPrecision(6)));
}

// Keys whose Genui fields are numbers or booleans (the rest are read as strings by GenuiKit's strict reader).
const NUMERIC_KEYS = new Set([
	"gap",
	"width",
	"height",
	"cols",
	"columns",
	"span",
	"current",
	"length",
	"size",
	"angle",
	"opacity",
	"location",
	"thickness",
	"lineWidth",
	"stroke",
	"diameter",
	"cornerRadius",
	"radius",
	"percent",
	"progress",
]);
const BOOLEAN_KEYS = new Set(["wrap", "spacer", "mono", "center", "flat", "hero", "panel", "circle", "showValue", "showPercent", "disabled", "enabled"]);

// Fields whose meaning depends on the node drawing them: a ring's `value`/`total` are numbers where a stat's
// `value` is text, and a toggle's `value` is a boolean. GenuiWidget's reader (genui-swift 0.4.0) is strict about
// both, so a binding there is coerced by the node's type.
const NUMERIC_NODE_KEYS: Record<string, readonly string[]> = {
	ring: ["value", "total", "max", "percent", "progress", "size", "diameter", "thickness", "lineWidth", "stroke"],
	gauge: ["value", "total", "max", "percent", "progress", "size", "diameter", "thickness", "lineWidth", "stroke"],
	bar: ["value", "total", "max", "percent", "progress", "height"],
	progress: ["value", "total", "max", "percent", "progress", "height", "size", "diameter", "thickness", "lineWidth", "stroke"],
	spark: ["values", "data", "points", "spark", "height"],
	sparkline: ["values", "data", "points", "spark", "height"],
	stat: ["spark"],
	image: ["width", "height", "cornerRadius", "radius"],
	img: ["width", "height", "cornerRadius", "radius"],
	photo: ["width", "height", "cornerRadius", "radius"],
	avatar: ["size", "width", "height"],
};
const BOOLEAN_NODE_KEYS: Record<string, readonly string[]> = {
	image: ["circle"],
	img: ["circle"],
	photo: ["circle"],
	avatar: ["circle"],
	bar: ["showValue", "showPercent"],
	progress: ["showValue", "showPercent"],
	button: ["disabled", "enabled"],
	toggle: ["value", "on", "checked", "isOn", "disabled", "enabled"],
	switch: ["value", "on", "checked", "isOn", "disabled", "enabled"],
};
const SERIES_NODE_TYPES = new Set(["spark", "sparkline", "stat"]);
const SERIES_KEYS = new Set(["values", "data", "points", "spark"]);
/** The most points a spark series may bind to (GenuiWidget's own limit). */
export const SERIES_MAX = 30;

/** The node type's own numeric keys (own-key lookup: a manifest type like "constructor" never reads a prototype). */
function nodeKeys(table: Record<string, readonly string[]>, type: string | undefined): readonly string[] | undefined {
	return type !== undefined && Object.hasOwn(table, type) ? table[type] : undefined;
}

function numericKey(key: string | undefined, type: string | undefined): boolean {
	if (key === undefined) return false;
	if (NUMERIC_KEYS.has(key)) return true;
	return nodeKeys(NUMERIC_NODE_KEYS, type)?.includes(key) ?? false;
}

function booleanKey(key: string | undefined, type: string | undefined): boolean {
	if (key === undefined) return false;
	const typed = nodeKeys(BOOLEAN_NODE_KEYS, type);
	if (typed !== undefined) return typed.includes(key);
	if (type !== undefined && Object.hasOwn(NUMERIC_NODE_KEYS, type)) return false;
	return BOOLEAN_KEYS.has(key);
}

/** A spark's numeric series bound from state: 2–30 finite numbers (or numeric strings), else undefined. */
function numericSeries(value: unknown): JsonValue[] | undefined {
	if (!Array.isArray(value) || value.length < 2) return undefined;
	const numbers: number[] = [];
	for (const item of value.slice(0, SERIES_MAX)) {
		if (typeof item === "number" && Number.isFinite(item)) numbers.push(item);
		else if (typeof item === "string" && item.trim() !== "" && Number.isFinite(Number(item))) numbers.push(Number(item));
		else if (typeof item === "boolean") numbers.push(item ? 1 : 0);
		else if (item === null) numbers.push(0);
		else return undefined;
	}
	return numbers;
}

/** One resolved scalar binding for `key`, or undefined when the field drops (missing, null, object or array). */
function coerceBinding(value: unknown, key: string | undefined, type: string | undefined): JsonValue | undefined {
	if (!isJsonScalar(value)) return undefined;
	const numeric = numericKey(key, type);
	const boolean = booleanKey(key, type);
	if (typeof value === "number") {
		if (numeric) return value;
		return shortNumber(value);
	}
	if (typeof value === "boolean") {
		if (boolean) return value;
		return value ? "true" : "false";
	}
	// A string: keep it, except numeric/boolean target fields accept a well-formed scalar spelled in text.
	if (numeric) {
		const trimmed = value.trim();
		if (trimmed !== "" && Number.isFinite(Number(trimmed))) return Number(trimmed);
	}
	if (boolean) {
		if (value === "true") return true;
		if (value === "false") return false;
	}
	return value;
}

function isBinding(value: unknown): value is { $: string } {
	if (!isRecord(value)) return false;
	const keys = Object.keys(value);
	return keys.length === 1 && keys[0] === "$" && typeof value.$ === "string";
}

class ViewLimitError extends Error {}

/** Resolves `value` (a manifest view subtree) against `data`, counting output nodes. `type` is the node type the
 * value sits under (a ring's `value` is a number, a stat's is text). */
function resolveValue(
	value: unknown,
	key: string | undefined,
	data: unknown,
	count: { nodes: number },
	type?: string,
): JsonValue | undefined {
	if (isBinding(value)) {
		const parts = pathParts(value.$);
		if (parts === undefined) return undefined;
		const found = lookupPath(data, parts);
		if (key !== undefined && SERIES_KEYS.has(key) && type !== undefined && SERIES_NODE_TYPES.has(type)) {
			const series = numericSeries(found);
			if (series !== undefined) return series;
		}
		return coerceBinding(found, key, type);
	}
	if (Array.isArray(value)) {
		const out: JsonValue[] = [];
		for (const item of value) {
			const resolved = resolveValue(item, key, data, count, type);
			if (resolved !== undefined) out.push(resolved);
		}
		return out;
	}
	if (isRecord(value)) {
		const nodeType = typeof value.type === "string" ? value.type.trim().toLowerCase() : undefined;
		if (nodeType !== undefined) {
			count.nodes += 1;
			if (count.nodes > VIEW_NODES_MAX) throw new ViewLimitError("too many nodes");
		}
		const out: Record<string, JsonValue> = {};
		for (const [name, child] of Object.entries(value)) {
			if (UNSAFE_KEYS.has(name)) continue;
			const resolved = resolveValue(child, name, data, count, nodeType ?? type);
			if (resolved !== undefined) out[name] = resolved;
		}
		return out;
	}
	if (value === null) return null;
	if (typeof value === "string" || typeof value === "boolean") return value;
	if (typeof value === "number") return Number.isFinite(value) ? value : undefined;
	return undefined;
}

function countTypedNodes(value: unknown): number {
	if (Array.isArray(value)) return value.reduce((sum: number, item) => sum + countTypedNodes(item), 0);
	if (!isRecord(value)) return 0;
	let count = typeof value.type === "string" ? 1 : 0;
	for (const child of Object.values(value)) count += countTypedNodes(child);
	return count;
}

/** Resolves a parsed manifest's view against the widget state: Genui JSON, or undefined when it is ineligible. */
export function resolveManifest(manifest: Manifest, state: unknown): JsonValue | undefined {
	let data: unknown = state;
	if (manifest.state !== undefined) {
		const parts = pathParts(manifest.state);
		if (parts === undefined) return undefined;
		data = lookupPath(state, parts);
	}
	const count = { nodes: 0 };
	let resolved: JsonValue | undefined;
	try {
		resolved = resolveValue(manifest.view, undefined, data, count);
		// v2 extras at the manifest's top level: resolved against the same data and node budget, then merged under
		// whatever the view itself already set (a spec nested in `view` wins).
		const extras: Record<string, JsonValue> = {};
		if (manifest.background !== undefined) {
			const background = resolveValue(manifest.background, "background", data, count);
			if (background !== undefined && background !== null) extras.background = background;
		}
		if (manifest.views !== undefined) {
			const views = resolveValue(manifest.views, "views", data, count);
			if (isRecord(views) && Object.keys(views).length > 0) extras.views = views;
		}
		if (manifest.containerBackground !== undefined) extras.containerBackground = manifest.containerBackground;
		if (Object.keys(extras).length > 0 && resolved !== undefined && resolved !== null && typeof resolved === "object") {
			if (Array.isArray(resolved)) {
				resolved = { items: resolved, ...extras };
			} else {
				resolved = { ...extras, ...(resolved as Record<string, JsonValue>) };
			}
		}
	} catch (error) {
		if (error instanceof ViewLimitError) return undefined;
		throw error;
	}
	if (resolved === undefined || resolved === null || typeof resolved !== "object") return undefined;
	if (count.nodes === 0 || countTypedNodes(resolved) === 0) return undefined;
	if (valueDepth(resolved) > VIEW_DEPTH_MAX) return undefined;
	if (bytesOf(resolved) > VIEW_MAX) return undefined;
	return resolved;
}

/** `manifestJson` (a manifest object's JSON text) resolved against `state`: Genui JSON or undefined. */
export function resolveView(manifestJson: string, state: unknown): JsonValue | undefined {
	let raw: unknown;
	try {
		raw = JSON.parse(manifestJson);
	} catch {
		return undefined;
	}
	const manifest = parseManifest(raw);
	return manifest === undefined ? undefined : resolveManifest(manifest, state);
}

/** The contract fields of a widget reference this module reads. */
type WidgetRef = {
	readonly newest: { readonly value: { readonly version: number } };
	readonly widgetState: { readonly value: { readonly value: unknown; readonly revision: number } };
};

/** Turns a widget's newest read into a source, or undefined when it has no valid manifest or resolved view. */
export function sourceFromRef(
	ref: WidgetRef,
	meta: { readonly session: string; readonly sessionName: string; readonly id: string; readonly name: string },
): WidgetSource | undefined {
	const state = ref.widgetState.value;
	const manifest = manifestOf(state.value);
	if (manifest === undefined) return undefined;
	const spec = resolveManifest(manifest, state.value);
	if (spec === undefined) return undefined;
	return {
		id: meta.id,
		session: meta.session,
		sessionName: meta.sessionName,
		name: meta.name,
		title: manifest.title,
		families: [...manifest.families],
		mode: manifest.mode,
		version: ref.newest.value.version,
		revision: state.revision,
		spec,
		updatedAt: Date.now(),
	};
}

/** The widget as a living thing of `session` (its name and Read-ticked contract ref), or a refusal. */
async function livingEntry(session: string, widget: string, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: WidgetKind.name, from: "here" });
	const { rows } = await until(things.list, () => true, ctx);
	const row = rows.find((entry) => entry.thing === widget);
	if (row === undefined) throw forbidden("ios: you may not read this widget");
	const ref = withTicks(await ctx.get(WidgetKind.contract, { workspace, thing: widget as WidgetId }), "read");
	if (ref === undefined) throw forbidden("ios: you may not read this widget");
	return { ref, name: row.name };
}

/** Resolved source of `widget` in `session`: null when it is not iOS-eligible; refused when not readable. */
export async function sourceOfWidget(session: string, widget: string, ctx: Caller): Promise<WidgetSource | null> {
	const { ref, name } = await livingEntry(session, widget, ctx);
	const { info } = await ctx.get(Workspace, { workspace: session as WorkspaceId });
	return sourceFromRef(ref, { session, sessionName: info.value.name, id: widget, name }) ?? null;
}

export type SourceQuery = {
	readonly session?: string;
	readonly ids?: string[];
};

/**
 * The catalog of sources across the person's sessions (at most 40 sessions scanned, 30 sources returned): sessions
 * in Home's order (newest touched first), and within a session its widgets in the session's own listing order.
 * `session`: only that session; `ids`: only those widget ids (still checked to live in the session).
 */
export async function sourcesOf(options: SourceQuery, ctx: Caller): Promise<{ sources: WidgetSource[] }> {
	const wanted = options.ids === undefined ? undefined : new Set(options.ids);
	if (wanted !== undefined && wanted.size === 0) return { sources: [] };
	let sessions: Awaited<ReturnType<typeof home>>["sessions"];
	try {
		({ sessions } = await home(ctx));
	} catch (error) {
		// A person with no presence in Pi's workspace sees an empty catalog, never another person's widgets.
		if (isChordError(error, "forbidden")) return { sources: [] };
		throw error;
	}
	let chosen = sessions;
	if (options.session !== undefined) chosen = sessions.filter((session) => session.id === options.session);
	chosen = chosen.slice(0, SOURCES_SESSIONS_MAX);
	const sources: WidgetSource[] = [];
	let remaining = wanted?.size ?? 0;
	for (const session of chosen) {
		if (sources.length >= SOURCES_MAX) break;
		if (wanted !== undefined && remaining === 0) break;
		let rows: { thing: string; name: string }[];
		try {
			const things = await ctx.get(ThingsList, {
				workspace: session.id as WorkspaceId,
				kind: WidgetKind.name,
				from: "here",
			});
			rows = (await until(things.list, () => true, ctx)).rows.map((row) => ({ thing: row.thing, name: row.name }));
		} catch (error) {
			if (!isChordError(error, "forbidden")) {
				reportError(`ios: the widgets of ${session.id} could not be listed for sources`, error, ctx);
			}
			continue;
		}
		for (const row of rows) {
			if (sources.length >= SOURCES_MAX) break;
			if (wanted !== undefined && !wanted.has(row.thing)) continue;
			try {
				const ref = withTicks(
					await ctx.get(WidgetKind.contract, { workspace: session.id as WorkspaceId, thing: row.thing as WidgetId }),
					"read",
				);
				if (ref === undefined) continue;
				const source = sourceFromRef(ref, {
					session: session.id,
					sessionName: session.name,
					id: row.thing,
					name: row.name,
				});
				if (source !== undefined) {
					sources.push(source);
					if (wanted !== undefined) {
						wanted.delete(row.thing);
						remaining -= 1;
					}
				}
			} catch (error) {
				if (!isChordError(error, "forbidden")) {
					reportError(`ios: the widget ${row.thing} of ${session.id} could not be read for sources`, error, ctx);
				}
			}
		}
	}
	return { sources };
}

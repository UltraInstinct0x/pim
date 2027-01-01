// The HTML widgets a session holds: what lives there (its name, newest version, the errors an open frame reported) and
// the one-time address a version runs at. The address is the widgets plugin's own frame route (`/x/pi.html-widgets/
// frame/…`): the app loads it in a web view of its own, under the sandbox and content policy that route serves, never
// the widget's HTML in Pi's page (`pi.html-widgets`'s README, "Rules": HTML in the Pi's page would run with the
// person's sign-in).

import {
	type Ctx,
	forbidden,
	isChordError,
	type PiRoamPrincipal,
	reportError,
	ThingsList,
	until,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { type WidgetId, WidgetKind } from "@earendil-works/pi-roam/v1/html-widgets";

type Caller = Ctx<PiRoamPrincipal>;

/** A widget as the app lists it: what it is called, its newest version, and how many errors that version reported. */
export type WidgetRow = {
	readonly id: string;
	readonly name: string;
	readonly version: number;
	readonly errors: number;
};

/** The widgets living in session `session`, as the person may read them: those there, not ones coming down from above. */
export async function widgetsOf(session: string, ctx: Caller): Promise<{ widgets: WidgetRow[] }> {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: WidgetKind.name, from: "here" });
	const { rows } = await until(things.list, () => true, ctx);
	const widgets = await Promise.all(rows.map((row) => widgetRow(session, row.thing, row.name, ctx)));
	return { widgets: widgets.filter((row) => row !== undefined) };
}

async function widgetRow(session: string, thing: string, name: string, ctx: Caller): Promise<WidgetRow | undefined> {
	try {
		const ref = withTicks(await ctx.get(WidgetKind.contract, { workspace: session as WorkspaceId, thing: thing as WidgetId }), "read");
		if (ref === undefined) return undefined;
		const newest = ref.newest.value;
		const reported = ref.errors.value;
		return {
			id: thing,
			name,
			version: newest.version,
			// The plugin keeps errors for the newest version only; one older row is never this version's.
			errors: reported.version === newest.version ? reported.errors.length : 0,
		};
	} catch (error) {
		// Deleted or closed to the person since the list was read: not there, and no reason to show none of the others.
		if (!isChordError(error, "forbidden")) reportError(`ios: the widget ${thing} of ${session} could not be read`, error, ctx);
		return undefined;
	}
}

/**
 * Version `version` (the newest when left out) of widget `widget` in session `session`: its number and the one-time
 * address of the widget route that serves it into its sandboxed frame, signed in as the person asking, with the
 * newest version and the errors it reported. Only a widget living in the session: the same ones `widgetsOf` lists.
 */
export async function widgetFrame(session: string, widget: string, version: number | undefined, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: WidgetKind.name, from: "here" });
	const { rows } = await until(things.list, () => true, ctx);
	if (!rows.some((row) => row.thing === widget)) throw forbidden("ios: you may not read this widget");
	const ref = withTicks(await ctx.get(WidgetKind.contract, { workspace, thing: widget as WidgetId }), "read");
	if (ref === undefined) throw forbidden("ios: you may not read this widget");
	const frame = await ref.frame(version === undefined ? {} : { version }, ctx);
	const newest = ref.newest.value;
	const reported = ref.errors.value;
	return {
		version: frame.version,
		url: frame.url,
		// The newest version and its errors, from the same read: a card needs no second request for the session's list.
		newestVersion: newest.version,
		errors: reported.version === newest.version ? reported.errors.length : 0,
	};
}

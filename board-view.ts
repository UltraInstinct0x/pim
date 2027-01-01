// What the board app draws for its address, and where a card links: pure functions of the host's app props
// (`AppProps`: root, path, focus, piece) and the view order's pick, so each case is one test.
//
// Pi Roam's app order (`app-order.js`: `pickApp`, `appOfLink`) gives an app its `root` only where the path names it in
// Opens with; anywhere else (an app named by `?app=`, Switch app, or a place deeper than its root) `root` is `null`
// and `focus` is the address's workspace (`page-view.js`: `fromApp` makes `focus` `null` only at the app's start).
// So a workspace focus is a place the board lays out (its children), never a target it cannot show: only a thing, a
// person or a group is outside what a board of places shows. At the app's start `focus` is `null` and the place is
// the path's last row (or the root, or Pi at home); a Settings piece there is that place's Settings face.

import { PI_WORKSPACE, type PathRow, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import type { Destination, SettingsTarget, Target } from "@earendil-works/pi-roam/v1/web";
import type { ViewPick } from "@earendil-works/pi-roam/v1/web/kit";
import type { CardRow } from "./board-columns.ts";
import type { BoardPiece } from "./board-route.ts";

/** What the board app's main area shows. */
export type BoardScreen =
	| { readonly kind: "settings"; readonly target: SettingsTarget }
	| { readonly kind: "cannot-show"; readonly target: Target }
	| { readonly kind: "board"; readonly place: WorkspaceId };

/** The screen for the app's props: a place's board, a focused place's or thing's Settings face, or `AppCannotShow`. */
export function boardScreen({
	root,
	path,
	focus,
	piece,
}: {
	readonly root: WorkspaceId | null;
	readonly path: readonly Pick<PathRow, "workspace">[];
	readonly focus: Target | null;
	readonly piece: BoardPiece;
}): BoardScreen {
	// The place whose rows the board lays out: the path's last row, or the app's root, or Pi at home.
	const place: WorkspaceId = path.at(-1)?.workspace ?? root ?? PI_WORKSPACE;
	if (piece === "settings") {
		// The focused place's face; at the app's start the focus is `null` and the place itself is focused (no place
		// at home, where there is no Settings face to host).
		const last = path.at(-1)?.workspace;
		const focused: Target | undefined = focus ?? (last === undefined ? undefined : { kind: "workspace", workspace: last });
		if (focused?.kind === "workspace" || focused?.kind === "thing") return { kind: "settings", target: focused };
	}
	if (focus === null) return { kind: "board", place };
	// A workspace focus is the place the board lays out: `focus.workspace` (the path's last row for a workspace target).
	if (focus.kind === "workspace") return { kind: "board", place: focus.workspace };
	// A thing, a person or a group is not a place whose children a board could lay out.
	return { kind: "cannot-show", target: focus };
}

/**
 * Where a card links: a place that holds places stays in the board and shows its children (a workspace link, from
 * this app: `appOfLink` keeps it in the board unless the place's own Opens with names another app); a leaf (a
 * session) holds none, so it opens the place itself in its own view by the view order's pick (the destination
 * `AppCannotShow`'s "Open with its default" uses), never the address without `?view=`, where the path's Opens with
 * could name the board again. While the order loads (or ends at no view), the card falls back to the workspace link.
 */
export function cardLink(
	row: Pick<CardRow, "workspace" | "leaf">,
	pick: ViewPick | undefined,
): { readonly target: Target; readonly to?: Destination } {
	const target: Target = { kind: "workspace", workspace: row.workspace as WorkspaceId };
	if (!row.leaf || pick === undefined) return { target };
	if (pick.kind === "view") return { target, to: { kind: "view", view: pick.shown.entry.id } };
	if (pick.kind === "settings") return { target, to: { kind: "settings" } };
	return { target };
}

// The board app's piece of the address: no segments is the board itself, `~settings` the focused place's Settings
// face (the app draws it in its own main area, as an app that hosts a Settings face does).
//
// The board has one screen, so the piece carries only the one alternative: a malformed piece (anything else) is
// `undefined`, and the host falls back to the start.

import type { RouteShape } from "@earendil-works/pi-roam/v1/web";

/** What the board shows: the board, or the focused place's Settings face. */
export type BoardPiece = "board" | "settings";

/** The board app's route shape. */
export const boardRoute: RouteShape<BoardPiece> = {
	parse: (segments) =>
		segments.length === 0
			? { value: "board", inner: [] }
			: segments.length === 1 && segments[0] === "~settings"
				? { value: "settings", inner: [] }
				: undefined,
	format: (value) => (value === "settings" ? ["~settings"] : []),
};

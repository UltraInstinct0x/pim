// The plugin's one catalog (`khosla.ios`): Pim's title in the launcher, and the board app's title, columns and
// sentences. One namespace, one catalog per locale: two catalogs in one namespace would be reported as a conflict
// and the host's `renderMessage` would render a message of the other from the first declaration's keys only.

import type { Column } from "./board-columns.ts";
import { iosPlugin } from "./plugin.ts";

export const messages = iosPlugin.messages({
	en: {
		title: "Pim",
		app: "Board",
		needsYou: "Needs you",
		failed: "Failed",
		working: "Working",
		unread: "New answers",
		idle: "Idle",
		count: (n: number) => (n === 1 ? "1 place" : `${n} places`),
		empty: "Nothing here yet",
		loading: "Loading…",
		colophon:
			"Each place here is laid out by what it asks of you now: a run that failed, a run going on, an answer you have not opened yet, or nothing waiting.",
		settings: "Settings",
	},
});

/** The message key of each column's name. */
export const COLUMN_KEY: Readonly<Record<Column, "needsYou" | "failed" | "working" | "unread" | "idle">> = {
	"needs-you": "needsYou",
	failed: "failed",
	working: "working",
	unread: "unread",
	idle: "idle",
};

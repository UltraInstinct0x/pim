// The board app's texts: its title in Switch app, its columns' names, and the few sentences it shows.

import type { Column } from "./board-columns.ts";
import { iosPlugin } from "./plugin.ts";

export const boardMessages = iosPlugin.messages({
	en: {
		app: "Board",
		needsYou: "Needs you",
		failed: "Failed",
		working: "Working",
		unread: "New answers",
		idle: "Idle",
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

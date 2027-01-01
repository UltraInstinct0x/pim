// A board's columns, as pure functions: which column a workspace row's facts put it in.
//
// The facts are the ones the things layer already keeps on every workspace row (`ChildRow.presence`: its
// `attention`, `summary`, `marks` and `touchedAt`), so the board needs no store, no kind and no route of its
// own: a workspace is a card, and its column is what it asks of its viewer right now. For a session the rule
// is exactly the one every sidebar row already follows (`markOf` in the sessions plugin's `status.ts`): a run
// that failed, a run under way, an answer the reader has not opened yet, else idle. The board adds only:
//   - the columns' order (what asks most of a person first),
//   - `needs-you`, the World's attention for a place that waits on a person (nothing produces it for sessions
//     today: the column is drawn only while it has cards, see `shownColumns`).
//
// An inert row (on a path to where the reader is present, not present there) has no facts and no address to
// open: it is left out.

/** A card's column. */
export type Column = "needs-you" | "failed" | "working" | "unread" | "idle";

/**
 * Every column, in the order the board draws them: what waits on the reader first (a question, a crash), then
 * what runs, then answers not looked at yet, the rest last.
 */
export const COLUMNS: readonly Column[] = ["needs-you", "failed", "working", "unread", "idle"];

/** The columns the board draws whenever it has any card, empty or not: the three a session's own status has, and the rest. */
const ALWAYS: readonly Column[] = ["failed", "working", "unread", "idle"];

/** The reader's read mark's name on a row (`pi.sessions.read-at`, the sessions plugin's mark). */
export const READ_AT = "pi.sessions.read-at";

/** What a present row's facts are: the presence row's own fields (`ChildRow.presence` when it is present). */
export type PresentRow = {
	readonly kind: "present";
	readonly touchedAt: number;
	readonly attention: "failed" | "needs-you" | "none" | "working";
	readonly summary: Readonly<Record<string, unknown>> | null;
	readonly marks: Readonly<Record<string, string | number | boolean>>;
};

/** The least a row needs to be a card: its id, its kind, its name and how the caller stands there. */
export type CardRow = {
	readonly workspace: string;
	readonly kind: string;
	readonly name: string;
	readonly leaf: boolean;
	readonly presence: PresentRow | { readonly kind: "inert" };
};

/** A card on the board: the row, and the column its facts put it in. */
export type Card<R extends CardRow = CardRow> = {
	readonly row: R;
	readonly column: Column;
};

/**
 * The column a present row's facts put it in: the World's attention first (`needs-you`, `failed`, `working`;
 * a session's facts raise only the last two), else the reader's read mark against the summary's `answeredAt`
 * (`unread`: an answer came and the reader has not opened it), else `idle`. The mark and the summary are open
 * maps, so each value's type is told by `typeof` (as `markOf` does).
 */
export function columnOf(presence: PresentRow): Column {
	if (presence.attention === "needs-you") return "needs-you";
	if (presence.attention === "failed") return "failed";
	if (presence.attention === "working") return "working";
	const read = presence.marks[READ_AT];
	const answered = presence.summary?.answeredAt;
	return typeof read === "number" && typeof answered === "number" && read < answered ? "unread" : "idle";
}

/** A present row's touch time; inert rows have none and are left out before this is asked. */
function touchedOf(row: CardRow): number {
	return row.presence.kind === "present" ? row.presence.touchedAt : 0;
}

/**
 * The board's cards: every present row in its column, `COLUMNS`' order, each column newest touch first (the
 * reader's eye lands on what just moved), ties in the order the list gave them. Inert rows are left out.
 */
export function boardCards<R extends CardRow>(rows: readonly R[]): readonly Card<R>[] {
	const cards: Card<R>[] = [];
	for (const row of rows) {
		if (row.presence.kind !== "present") continue;
		cards.push({ row, column: columnOf(row.presence) });
	}
	const order = (card: Card<R>) => COLUMNS.indexOf(card.column);
	return cards.sort((a, b) => {
		const byColumn = order(a) - order(b);
		return byColumn !== 0 ? byColumn : touchedOf(b.row) - touchedOf(a.row);
	});
}

/** Each column's cards, the order `boardCards` gave them. */
export function byColumn<R extends CardRow>(cards: readonly Card<R>[]): Readonly<Record<Column, readonly Card<R>[]>> {
	return {
		"needs-you": cards.filter((card) => card.column === "needs-you"),
		failed: cards.filter((card) => card.column === "failed"),
		working: cards.filter((card) => card.column === "working"),
		unread: cards.filter((card) => card.column === "unread"),
		idle: cards.filter((card) => card.column === "idle"),
	};
}

/**
 * The columns to draw, in `COLUMNS`' order: the four a session's status can be, always (an empty column says
 * "nothing here", which is worth reading), and `needs-you` only while it has cards: no plugin raises that
 * attention on a session today, so an always-empty column would only puzzle. It appears the moment one does.
 * A place with no card at all (every row inert, or none) draws none of them: `BoardAppView` says "Nothing here
 * yet" instead of four empty columns.
 */
export function shownColumns(by: Readonly<Record<Column, readonly unknown[]>>): readonly Column[] {
	return COLUMNS.filter((column) => ALWAYS.includes(column) || by[column].length > 0);
}

/**
 * A failed card's reason code, as its summary gives it (Durable's `RunFailureReason`): the page turns it into
 * words through the sessions plugin's `useFailureWords`, never showing the code itself. `undefined` for any
 * other card or a summary without one.
 */
export function reasonOf(row: CardRow): string | undefined {
	if (row.presence.kind !== "present") return undefined;
	const reason = row.presence.summary?.reason;
	return typeof reason === "string" ? reason : undefined;
}

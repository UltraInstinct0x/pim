// The board app (`khosla.ios.board`): the places below the one the address is in, drawn as columns by what each asks
// of the reader right now (its facts: a run that failed, a run going on, an answer not opened yet, nothing waiting).
//
// It reads no kind of its own and stores nothing: every column is a pure read of the facts the things layer already
// keeps on a workspace row (`ChildRow.presence`, the same facts the coding rail colours its rows by), so the board is
// live wherever the page is, and it needs no server code, no store and no state of its own. A card is a link: a place
// that holds places opens its children in the board, a leaf (a session) opens itself in its own view (the view
// order's pick, `useViewOrder`), never a write.
//
// Where it draws: at a place (or at home) it lays that place's rows out, whether the address made the place the app's
// root or focused it (`boardScreen`: only a thing, a person or a group is a target it can't show, `AppCannotShow`);
// `~settings` hosts the focused place's Settings face in the app's own main area.

import { Container, Stack, Text } from "@earendil-works/elanor-react";
import type { WorkspaceId } from "@earendil-works/pi-roam/v1";
import {
	AppCannotShow,
	type AppProps,
	ErrorLine,
	NotAvailable,
	Settings,
	useLinks,
	useMessages,
	useNames,
	useWorkspace,
} from "@earendil-works/pi-roam/v1/web";
import { useViewOrder } from "@earendil-works/pi-roam/v1/web/kit";
import { useFailureWords } from "@earendil-works/pi-roam/v1/web/sessions";
import { useId, useMemo } from "react";
import { type Card, type CardRow, boardCards, byColumn as splitByColumn, reasonOf, shownColumns } from "./board-columns.ts";
import { BoardApp } from "./board-contract.ts";
import { boardScreen, cardLink } from "./board-view.ts";
import styles from "./board.module.css";
import type { BoardPiece } from "./board-route.ts";
import { COLUMN_KEY, messages } from "./messages.ts";

/**
 * What the board reads of a place: its children, whole and live (`children` is followed only while watched, so the
 * board sees a run start and an answer arrive without a reload), and nothing else: a row's facts come with them.
 * `Workspace.children` is a whole list (`self.list` without a page size: Chord's `moreAfter` is always false), so
 * there is no page to ask for.
 */
const CHILDREN = ["children"] as const;

/** The board app's view. */
export function BoardAppView({ root, path, focus, route }: AppProps<BoardPiece>) {
	const { t } = useMessages(messages);
	const screen = boardScreen({ root, path, focus, piece: route.value });
	// A Settings face opened in the app (a link or a move to a target's Settings from it) draws in its main area.
	if (screen.kind === "settings") {
		return (
			<Container>
				<Settings target={screen.target} />
			</Container>
		);
	}
	// The board shows places, not one thing, person or group: an app that can't show the target says so.
	if (screen.kind === "cannot-show") {
		return (
			<Container>
				<AppCannotShow app={BoardApp} target={screen.target} />
			</Container>
		);
	}
	return (
		<Container>
			<div className={styles.board} data-ios-board="">
				<Stack gap="medium">
					<Text>{t("colophon")}</Text>
					<Board place={screen.place} />
				</Stack>
			</div>
		</Container>
	);
}

/** The board of `place`: its columns, each the cards its facts put there. */
function Board({ place }: { readonly place: WorkspaceId }) {
	const { t } = useMessages(messages);
	const heading = useId();
	const hold = useWorkspace(place, CHILDREN);
	const rows = hold.kind === "ready" ? hold.held.data.children.rows : undefined;
	// Sorted and split once per list: an unchanged answer keeps every card's props.
	const board = useMemo(() => (rows === undefined ? undefined : ofRows(rows)), [rows]);
	if (hold.kind === "loading") return <Text>{t("loading")}</Text>;
	if (hold.kind === "unavailable") return <NotAvailable />;
	if (hold.kind === "failed") return <ErrorLine text={hold.error} />;
	// No card at all: four empty columns would only say "nothing here" four times.
	if (board === undefined || board.total === 0) return <Text>{t("empty")}</Text>;
	return (
		<div className={styles.columns} data-ios-board-columns="" data-ios-board-count={board.columns.length}>
			{board.columns.map((column) => (
				<section
					aria-labelledby={`${heading}-${column}`}
					className={styles.column}
					data-ios-board-column={column}
					key={column}
				>
					<header className={styles.head}>
						<h2 className={styles.name} id={`${heading}-${column}`}>
							{t(COLUMN_KEY[column])}
						</h2>
						<span className={styles.count}>{t("count", board.by[column].length)}</span>
					</header>
					<ol className={styles.cards}>
						{board.by[column].map((card) => (
							<CardLink card={card} key={card.row.workspace} />
						))}
					</ol>
				</section>
			))}
		</div>
	);
}

/**
 * One card: a link opening the place by its id (the page finds its path on arrival), its name and kind said, and a
 * failed run's words under them (never its code: the sessions plugin's `useFailureWords` says it as a person reads it).
 * A leaf card opens the place in its own view; a place that holds places stays in the board.
 */
function CardLink({ card }: { readonly card: Card }) {
	const links = useLinks();
	const names = useNames();
	const { row } = card;
	const workspace = row.workspace as WorkspaceId;
	// Only a leaf asks the view order where its own view goes; a place that holds places stays in the board.
	const pick = useViewOrder(row.leaf ? { kind: "workspace", workspace } : undefined, { where: "page" });
	const { target, to } = cardLink(row, row.leaf ? pick : undefined);
	const reason = card.column === "failed" ? reasonOf(row) : undefined;
	const failure = useFailureWords(reason === undefined ? undefined : { reason });
	return (
		<li>
			<a
				className={styles.card}
				data-ios-board-card={row.workspace}
				data-ios-board-kind={row.kind}
				href={links.href(target, to)}
			>
				<span className={styles.cardName}>{row.name}</span>
				<span className={styles.cardKind}>{names.kind(row.kind)}</span>
				{failure === undefined ? null : <span className={styles.cardFailure}>{failure}</span>}
			</a>
		</li>
	);
}

/** The rows' cards, split by column, with the columns to draw and the total count. */
function ofRows(rows: readonly CardRow[]): {
	readonly by: ReturnType<typeof splitByColumn>;
	readonly columns: ReturnType<typeof shownColumns>;
	readonly total: number;
} {
	const cards = boardCards(rows);
	const by = splitByColumn(cards);
	return { by, columns: shownColumns(by), total: cards.length };
}

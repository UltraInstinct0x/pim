// The board app (`khosla.ios.board`): the places below the one the address is in, drawn as columns by what each asks
// of the reader right now (its facts: a run that failed, a run going on, an answer not opened yet, nothing waiting).
//
// It reads no kind of its own and stores nothing: every column is a pure read of the facts the things layer already
// keeps on a workspace row (`ChildRow.presence`, the same facts the coding rail colours its rows by), so the board is
// live wherever the page is, and it needs no server code, no store and no state of its own. A card is a link that
// opens the place (by its id: the page finds its path on arrival, `useLinks`), never a write.
//
// Where it draws: at a place (or at home) it lays that place's rows out; on a target it can't show, `AppCannotShow`
// says so; `~settings` hosts the focused place's Settings face in the app's own main area.

import { Container, Stack, Text } from "@earendil-works/elanor-react";
import { PI_WORKSPACE, type WorkspaceId } from "@earendil-works/pi-roam/v1";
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
import { useFailureWords } from "@earendil-works/pi-roam/v1/web/sessions";
import { useMemo } from "react";
import { type Card, type CardRow, boardCards, byColumn as splitByColumn, reasonOf, shownColumns } from "./board-columns.ts";
import { BoardApp } from "./board-contract.ts";
import { boardMessages, COLUMN_KEY } from "./board-messages.ts";
import styles from "./board.module.css";
import type { BoardPiece } from "./board-route.ts";

/**
 * What the board reads of a place: its children, whole and live (`children` is followed only while watched, so the
 * board sees a run start and an answer arrive without a reload), and nothing else: a row's facts come with them.
 */
const CHILDREN = ["children"] as const;

/** The board app's view. */
export function BoardAppView({ root, path, focus, route }: AppProps<BoardPiece>) {
	const { t } = useMessages(boardMessages);
	// A Settings face opened in the app (a link or a move to a target's Settings from it) draws in its main area.
	if (route.value === "settings" && focus !== null && (focus.kind === "workspace" || focus.kind === "thing")) {
		return (
			<Container>
				<Settings target={focus} />
			</Container>
		);
	}
	if (focus !== null) {
		// The board shows places, not one thing, person or group: an app that can't show the target says so.
		return (
			<Container>
				<AppCannotShow app={BoardApp} target={focus} />
			</Container>
		);
	}
	// The place whose rows the board lays out: the path's last row, or Pi at home.
	const place: WorkspaceId = path.at(-1)?.workspace ?? root ?? PI_WORKSPACE;
	return (
		<Container>
			<Stack gap="medium" data-ios-board="">
				<Text>{t("colophon")}</Text>
				<Board place={place} />
			</Stack>
		</Container>
	);
}

/** The board of `place`: its columns, each the cards its facts put there. */
function Board({ place }: { readonly place: WorkspaceId }) {
	const { t } = useMessages(boardMessages);
	const hold = useWorkspace(place, CHILDREN);
	const rows = hold.kind === "ready" ? hold.held.data.children.rows : undefined;
	// Sorted and split once per list: an unchanged answer keeps every card's props.
	const board = useMemo(() => (rows === undefined ? undefined : ofRows(rows)), [rows]);
	if (hold.kind === "loading") return <Text>{t("loading")}</Text>;
	if (hold.kind === "unavailable") return <NotAvailable />;
	if (hold.kind === "failed") return <ErrorLine text={hold.error} />;
	if (board === undefined || board.total === 0) return <Text>{t("empty")}</Text>;
	return (
		<div className={styles.columns} data-ios-board-columns="">
			{board.columns.map((column) => (
				<section className={styles.column} data-ios-board-column={column} key={column}>
					<header className={styles.head}>
						<span className={styles.name}>{t(COLUMN_KEY[column])}</span>
						<span className={styles.count}>{board.by[column].length}</span>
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
 */
function CardLink({ card }: { readonly card: Card }) {
	const links = useLinks();
	const names = useNames();
	const { row } = card;
	const reason = card.column === "failed" ? reasonOf(row) : undefined;
	const failure = useFailureWords(reason === undefined ? undefined : { reason });
	return (
		<li>
			<a
				className={styles.card}
				data-ios-board-card={row.workspace}
				data-ios-board-kind={row.kind}
				href={links.href({ kind: "workspace", workspace: row.workspace as WorkspaceId })}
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

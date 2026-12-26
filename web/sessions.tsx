// A session as Pim's lists show it: its row, what it does now, and what can be done with it.

import { type EpochMs, Workspace, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import type { ConversationKey } from "@earendil-works/pi-roam/v1/harness";
import { AgentConversation, ROOT_MAIN } from "@earendil-works/pi-roam/v1/sessions";
import {
	ActionRow,
	ArchiveIcon,
	ChatBubbleIcon,
	CheckIcon,
	ChoiceRow,
	EditIcon,
	ErrorLine,
	FolderIcon,
	KeepIcon,
	KeepOffIcon,
	RowList,
	RowSheet,
	StopCircleIcon,
	useMessages,
	usePreHold,
} from "@earendil-works/pi-roam/v1/web";
import { TimeAgo, useSessionAgent } from "@earendil-works/pi-roam/v1/web/sessions";
import { preHoldSessionComposer } from "@earendil-works/pi-roam/v1/web/transcript";
import { memo, type ReactNode, useCallback, useRef, useState } from "react";
import { messages } from "../messages.ts";
import { useGo } from "./go.ts";
import { Glyph } from "./marks.tsx";
import styles from "./pim.module.css";
import { usePimAction } from "./pim.ts";
import { type Session, useTree } from "./tree.ts";

const ACTIVITY = ["activity"] as const;
const NO_READ = [] as const;

/** Holds a session as it is pressed, before the finger lifts: its screen then opens with what it needs already here. */
function useAhead() {
	const preHold = usePreHold();
	return useCallback(
		({ id, main }: Session) => {
			const conversation = (main ?? ROOT_MAIN) as ConversationKey;
			preHold(Workspace, { workspace: workspaceOf(id) }, ACTIVITY);
			preHold(AgentConversation, { session: id, conversation }, NO_READ);
			preHoldSessionComposer(preHold, id, conversation);
		},
		[preHold],
	);
}

/** A session is a workspace, by the same id. */
export function workspaceOf(session: Session["id"]): WorkspaceId {
	return session as unknown as WorkspaceId;
}

/** One line of a list: a press opens the session, a long press shows what can be done with it. */
export const SessionRow = memo(function SessionRow({
	session,
	mark = true,
	detail,
	selected,
	onSelect,
}: {
	readonly session: Session;
	/** Its space's mark leads it: in a list of several spaces. */
	readonly mark?: boolean;
	readonly detail?: ReactNode;
	/** Given while several are being picked. */
	readonly selected?: boolean | undefined;
	readonly onSelect?: ((session: Session) => void) | undefined;
}) {
	const { t } = useMessages(messages);
	const { href, open } = useGo();
	const ahead = useAhead();
	const [menu, setMenu] = useState(false);
	const press = useLongPress(() => setMenu(true));
	const { id, name, space, status, reason, touchedAt } = session;
	const route = { kind: "session", session: id } as const;
	const line = detail ?? (status === "failed" ? (reason === null ? t("failed") : t("failedWhy", reason)) : undefined);
	const lead = mark ? <Glyph seed={space?.id ?? id} /> : null;
	return (
		<li className={styles.item} data-pim-session={id} data-scroll-anchor={id}>
			<a
				aria-current={selected ? "true" : undefined}
				className={styles.row}
				href={href(route)}
				onClick={(event) => {
					if (event.metaKey || event.ctrlKey) return;
					event.preventDefault();
					if (press.took()) return;
					if (onSelect !== undefined) onSelect(session);
					else open(route);
				}}
				onContextMenu={(event) => {
					event.preventDefault();
					setMenu(true);
				}}
				onPointerCancel={press.end}
				onPointerDown={(event) => {
					ahead(session);
					press.down(event);
				}}
				onPointerMove={press.move}
				onPointerUp={press.end}
			>
				{selected === undefined ? (
					lead
				) : (
					<span className={styles.check} data-on={selected || undefined}>
						{selected ? <CheckIcon /> : null}
					</span>
				)}
				<span className={styles.words}>
					<span className={styles.name} data-strong={status === "unread" || status === "needs-you" || undefined}>
						{name}
					</span>
					{line === undefined ? null : (
						<span className={styles.line} data-failed={status === "failed" || undefined}>
							{line}
						</span>
					)}
				</span>
				<span className={styles.end}>
					{status === "working" ? (
						<span aria-label={t("working")} className={styles.busy} role="img" />
					) : status === "unread" || status === "needs-you" ? (
						<span aria-label={t(status === "unread" ? "newAnswers" : "needsYou")} className={styles.dot} data-status={status} role="img" />
					) : null}
					<TimeAgo at={touchedAt as EpochMs} className={styles.time} />
				</span>
			</a>
			{menu ? <SessionMenu onClose={() => setMenu(false)} session={session} /> : null}
		</li>
	);
});

/** A session at work: what it does now, its agents, and a way to stop it. */
export function WorkingRow({ session }: { readonly session: Session }) {
	const { t } = useMessages(messages);
	const { run, pending, error } = usePimAction();
	return (
		<>
			<div className={styles.working}>
				<ul className={styles.list}>
					<SessionRow detail={<Doing session={session} />} session={session} />
				</ul>
				<button
					aria-label={t("stop", session.name)}
					className={styles.icon}
					disabled={pending}
					onClick={() => void run((pim, ctx) => pim.stop({ session: session.id }, ctx))}
					type="button"
				>
					<StopCircleIcon />
				</button>
			</div>
			<ErrorLine text={error} />
		</>
	);
}

const AGENT = ["conversations", "main"] as const;

/** What a session does now, in a few words, live. */
function Doing({ session }: { readonly session: Session }) {
	const { t } = useMessages(messages);
	const hold = useSessionAgent(session.id, AGENT);
	if (hold.kind !== "ready") return t("starting");
	const { conversations, main } = hold.held.data;
	const run = conversations.rows.find((row) => row.conversation === main)?.run;
	const agents = conversations.rows.filter((row) => row.conversation !== main && row.run.kind === "busy").length;
	const step = run?.kind === "busy" ? run.work?.step : undefined;
	const words = step?.kind === "tools" ? t(wordsOf(step.names[0] ?? "")) : t("thinking");
	return agents === 0 ? words : `${words} · ${t("agentsCount", agents)}`;
}

function wordsOf(tool: string) {
	switch (tool) {
		case "bash":
			return "runsCommand";
		case "codemode":
			return "runsScript";
		case "read":
			return "reads";
		case "edit":
		case "write":
			return "edits";
		default:
			return /search|fetch|web/i.test(tool) ? "searches" : "usesTool";
	}
}

/** What can be done with a session: a sheet from the bottom on a phone. `onGone`: it was archived, the sheet closed. */
export function SessionMenu({
	session,
	onClose,
	onGone,
}: {
	readonly session: Session;
	readonly onClose: () => void;
	readonly onGone?: () => void;
}) {
	const { t } = useMessages(messages);
	const { spaces } = useTree();
	const { run, error } = usePimAction();
	const [moves, setMoves] = useState(false);
	const gone = useRef(false);
	const { id, name, space, pinned } = session;
	return (
		<RowSheet
			Icon={moves ? FolderIcon : ChatBubbleIcon}
			line={space?.name ?? t("noSpace")}
			note={moves ? undefined : t("archiveNote")}
			onClose={() => {
				onClose();
				if (gone.current) onGone?.();
			}}
			onRename={async (next) => {
				const done = await run((pim, ctx) => pim.rename({ workspace: workspaceOf(id), name: next }, ctx));
				if (done.kind === "failed") throw new Error(done.error);
			}}
			title={name}
		>
			{({ close, rename }) => {
				const then = async (work: Promise<{ readonly kind: string }>, away = false) => {
					if ((await work).kind !== "done") return;
					gone.current = away;
					close();
				};
				if (moves)
					return (
						<RowList>
							{[null, ...spaces].map((to) => (
								<ChoiceRow
									Icon={FolderIcon}
									current={(space?.id ?? "") === (to?.id ?? "")}
									key={to?.id ?? ""}
									name={to?.name ?? t("noSpace")}
									onChoose={() => void then(run((pim, ctx) => pim.move({ session: id, to: to?.id ?? "" }, ctx)))}
								/>
							))}
							<ErrorLine text={error} />
						</RowList>
					);
				return (
					<RowList>
						<ActionRow
							Icon={pinned ? KeepOffIcon : KeepIcon}
							label={t(pinned ? "unpin" : "pin")}
							onChoose={() => void then(run((pim, ctx) => pim.pin({ session: id, pinned: !pinned }, ctx)))}
							plain
						/>
						<ActionRow Icon={EditIcon} label={t("rename")} onChoose={rename} plain />
						<ActionRow Icon={FolderIcon} label={t("move")} onChoose={() => setMoves(true)} plain />
						<ActionRow
							Icon={ArchiveIcon}
							danger
							label={t("archive")}
							onChoose={() => void then(run((pim, ctx) => pim.archive({ session: id }, ctx)), true)}
						/>
						<ErrorLine text={error} />
					</RowList>
				);
			}}
		</RowSheet>
	);
}

/** A press held still for half a second; the click its end would make is taken (`took`). */
function useLongPress(run: () => void) {
	const at = useRef<{ x: number; y: number; timer: ReturnType<typeof setTimeout> } | undefined>(undefined);
	const fired = useRef(false);
	const end = () => {
		clearTimeout(at.current?.timer);
		at.current = undefined;
	};
	return {
		down: (event: { readonly pointerType: string; readonly clientX: number; readonly clientY: number }) => {
			fired.current = false;
			end();
			if (event.pointerType === "mouse") return;
			const timer = setTimeout(() => {
				fired.current = true;
				run();
			}, 480);
			at.current = { x: event.clientX, y: event.clientY, timer };
		},
		move: (event: { readonly clientX: number; readonly clientY: number }) => {
			if (at.current !== undefined && Math.hypot(event.clientX - at.current.x, event.clientY - at.current.y) > 8) end();
		},
		end,
		took: () => {
			const was = fired.current;
			fired.current = false;
			return was;
		},
	};
}

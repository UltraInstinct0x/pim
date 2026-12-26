// The lists of sessions: all of them, a space's, and the archived ones.

import { Button } from "@earendil-works/elanor-react";
import type { WorkspaceId } from "@earendil-works/pi-roam/v1";
import {
	ActionRow,
	ArchiveIcon,
	ChoiceRow,
	EditIcon,
	ErrorLine,
	FolderIcon,
	MoreHorizIcon,
	RowList,
	RowSheet,
	SearchField,
	StopCircleIcon,
	UnarchiveIcon,
	useMessages,
	useSheet,
} from "@earendil-works/pi-roam/v1/web";
import { useEffect, useState } from "react";
import { messages } from "../messages.ts";
import { Ask } from "./ask.tsx";
import { Bar } from "./bar.tsx";
import { Waiting } from "./goals.tsx";
import { Rows, Section } from "./home.tsx";
import styles from "./pim.module.css";
import { usePimAction } from "./pim.ts";
import { SessionRow } from "./sessions.tsx";
import { type Session, useTree } from "./tree.ts";

export function All() {
	const { t } = useMessages(messages);
	const { spaces, sessions, live } = useTree();
	const [query, setQuery] = useState("");
	const [picked, setPicked] = useState<ReadonlySet<string>>();
	const words = query.toLowerCase().split(/\s+/).filter((word) => word !== "");
	const found = sessions.filter(({ name, space }) => {
		const text = `${name} ${space?.name ?? ""}`.toLowerCase();
		return words.every((word) => text.includes(word));
	});
	const toggle = ({ id }: Session) =>
		setPicked((before) => new Set(before?.has(id) ? [...before].filter((it) => it !== id) : [...(before ?? []), id]));
	const groups = [null, ...spaces].map((space) => ({ space, rows: found.filter((it) => (it.space?.id ?? null) === (space?.id ?? null)) }));
	return (
		<>
			<div className={styles.screen}>
				<header className={styles.title}>
					<h1>{picked === undefined ? t("all") : t("selected", picked.size)}</h1>
					<Button hierarchy="tertiary" onClick={() => setPicked(picked === undefined ? new Set() : undefined)}>
						{t(picked === undefined ? "select" : "done")}
					</Button>
				</header>
				<SearchField autoFocus={false} onChange={setQuery} placeholder={t("search")} value={query} />
				{found.length === 0 ? (
					live ? <p className={styles.empty}>{t(words.length === 0 ? "emptyAll" : "noMatch")}</p> : <Waiting />
				) : null}
				{groups.map(({ space, rows }) =>
					rows.length === 0 ? null : (
						<Section key={space?.id ?? ""} title={space?.name ?? t("unsorted")}>
							<ul className={styles.list}>
								{rows.map((session) => (
									<SessionRow
										key={session.id}
										mark={false}
										onSelect={picked === undefined ? undefined : toggle}
										selected={picked?.has(session.id)}
										session={session}
									/>
								))}
							</ul>
						</Section>
					),
				)}
			</div>
			{picked === undefined ? null : <Together onDone={() => setPicked(undefined)} picked={sessions.filter(({ id }) => picked.has(id))} />}
		</>
	);
}

/** What can be done with several sessions at once. */
function Together({ picked, onDone }: { readonly picked: readonly Session[]; readonly onDone: () => void }) {
	const { t } = useMessages(messages);
	const { spaces } = useTree();
	const { run, pending, error } = usePimAction();
	const sheet = useSheet();
	type Call = Parameters<typeof run<null>>[0];
	/** One after another: a refusal ends it, its words shown, the rest untouched. */
	const each = async (call: (session: Session) => Call) => {
		for (const session of picked) if ((await run(call(session))).kind !== "done") return;
		onDone();
	};
	const off = picked.length === 0 || pending;
	return (
		<div className={styles.together}>
			<ErrorLine text={error} />
			<div>
				<Button
					disabled={off || !picked.some(({ status }) => status === "working")}
					hierarchy="tertiary"
					iconStart={<StopCircleIcon />}
					onClick={() => void each(({ id }) => (pim, ctx) => pim.stop({ session: id }, ctx))}
				>
					Stop
				</Button>
				<Button disabled={off} hierarchy="tertiary" iconStart={<FolderIcon />} onClick={() => sheet.open("move")}>
					{t("move")}
				</Button>
				<Button disabled={off} hierarchy="tertiary" iconStart={<ArchiveIcon />} onClick={() => void each(({ id }) => (pim, ctx) => pim.archive({ session: id }, ctx))}>
					{t("archive")}
				</Button>
			</div>
			{sheet.isOpen("move") ? (
				<RowSheet Icon={FolderIcon} line={t("selected", picked.length)} onClose={sheet.close} title={t("move")}>
					{({ close }) => (
						<RowList>
							{[null, ...spaces].map((to) => (
								<ChoiceRow
									Icon={FolderIcon}
									key={to?.id ?? ""}
									name={to?.name ?? t("noSpace")}
									onChoose={() => {
										close();
										void each(({ id }) => (pim, ctx) => pim.move({ session: id, to: to?.id ?? "" }, ctx));
									}}
								/>
							))}
						</RowList>
					)}
				</RowSheet>
			) : null}
		</div>
	);
}

/** One space's sessions, and asking Pi in it. `""`: those in none. */
export function SpaceScreen({ space }: { readonly space: WorkspaceId | "" }) {
	const { t } = useMessages(messages);
	const { spaces, sessions, live } = useTree();
	const { run } = usePimAction();
	const sheet = useSheet();
	const name = space === "" ? t("unsorted") : (spaces.find(({ id }) => id === space)?.name ?? "");
	const inside = sessions.filter((it) => (it.space?.id ?? "") === space);
	const now = inside.filter(({ status }) => status === "working" || status === "needs-you");
	const rest = inside.filter((it) => !now.includes(it));
	return (
		<>
			<Bar
				end={
					space === "" ? null : (
						<button aria-label={t("more")} className={styles.icon} onClick={() => sheet.open("menu")} type="button">
							<MoreHorizIcon />
						</button>
					)
				}
				title={name}
			/>
			<div className={styles.screen} data-under-bar="">
				{inside.length === 0 ? live ? <p className={styles.empty}>{t("emptySpace")}</p> : <Waiting /> : null}
				<Rows mark={false} sessions={now} title={t("working")} />
				<ul className={styles.list}>
					{rest.map((session) => (
						<SessionRow key={session.id} mark={false} session={session} />
					))}
				</ul>
			</div>
			<Ask space={space} />
			{sheet.isOpen("menu") && space !== "" ? (
				<RowSheet
					Icon={FolderIcon}
					line={t("sessionsCount", inside.length)}
					onClose={sheet.close}
					onRename={async (next) => {
						const done = await run((pim, ctx) => pim.rename({ workspace: space, name: next }, ctx));
						if (done.kind === "failed") throw new Error(done.error);
					}}
					title={name}
				>
					{({ rename }) => (
						<RowList>
							<ActionRow Icon={EditIcon} label={t("rename")} onChoose={rename} plain />
						</RowList>
					)}
				</RowSheet>
			) : null}
		</>
	);
}

export function ArchivedScreen() {
	const { t } = useMessages(messages);
	const { run, ready, error } = usePimAction();
	const [rows, setRows] = useState<readonly { id: Session["id"]; name: string; parent: WorkspaceId }[]>();
	useEffect(() => {
		if (!ready) return;
		void run((pim, ctx) => pim.archived(ctx)).then((it) => it.kind === "done" && setRows(it.value));
	}, [ready, run]);
	return (
		<>
			<Bar title={t("archived")} />
			<div className={styles.screen} data-under-bar="">
				<ErrorLine text={error} />
				{rows === undefined ? <Waiting /> : rows.length === 0 ? <p className={styles.empty}>{t("archivedEmpty")}</p> : null}
				<ul className={styles.list}>
					{rows?.map(({ id, name, parent }) => (
						<li className={styles.working} key={id}>
							<span className={styles.words}>
								<span className={styles.name}>{name}</span>
							</span>
							<button
								aria-label={`${t("restore")}: ${name}`}
								className={styles.icon}
								onClick={() =>
									void run((pim, ctx) => pim.restore({ session: id, parent }, ctx)).then(
										(it) => it.kind === "done" && setRows((before) => before?.filter((row) => row.id !== id)),
									)
								}
								type="button"
							>
								<UnarchiveIcon />
							</button>
						</li>
					))}
				</ul>
			</div>
		</>
	);
}

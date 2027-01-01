// Home: what needs the person, what works, what is new, their spaces, and the next step of each goal.

import {
	AddIcon,
	ArchiveIcon,
	CheckRow,
	CodeIcon,
	DownloadIcon,
	ErrorLine,
	HomeIcon,
	InputRow,
	PersonIcon,
	RowList,
	RowNote,
	RowSheet,
	SettingsIcon,
	SheetFrame,
	SwitchRow,
	useLinks,
	useMessages,
	useSheet,
	ValueRow,
} from "@earendil-works/pi-roam/v1/web";
import { MeModalRoute } from "@earendil-works/pi-roam/v1/web/chrome";
import { useModalRouteHref } from "@earendil-works/pi-roam/v1/web/kit";
import { CodingApp } from "@earendil-works/pi-roam/v1/coding";
import { Button } from "@earendil-works/elanor-react";
import type { WorkspaceId } from "@earendil-works/pi-roam/v1";
import { type ReactNode, useState } from "react";
import { messages } from "../messages.ts";
import { iosPlugin } from "../plugin.ts";
import { useAlerts } from "./alerts.ts";
import { Ask } from "./ask.tsx";
import { NextStep } from "./goals.tsx";
import { useGo } from "./go.ts";
import { Glyph, PimMark } from "./marks.tsx";
import styles from "./pim.module.css";
import { usePim, usePimAction } from "./pim.ts";
import { QuestionCard, type Waiting } from "./questions.tsx";
import { SessionRow, WorkingRow } from "./sessions.tsx";
import { type Session, useTree } from "./tree.ts";

/** How many new answers and next steps Home shows: the rest is one tab away. */
const SHOWN = 5;

export function Home({ waiting }: { readonly waiting: readonly Waiting[] }) {
	const { t } = useMessages(messages);
	const { sessions, live } = useTree();
	const { goals, chief } = usePim();
	const sheet = useSheet();
	const working = sessions.filter(({ status }) => status === "working");
	const fresh = sessions.filter(({ status, id }) => (status === "unread" || status === "failed") && id !== chief);
	const pinned = sessions.filter((it) => it.pinned && !working.includes(it) && !fresh.includes(it));
	const next = (goals ?? []).filter((goal) => goal.next !== null).slice(0, SHOWN);
	const counts = [
		...(waiting.length === 0 ? [] : [t("needsCount", waiting.length)]),
		...(working.length === 0 ? [] : [t("workingCount", working.length)]),
	];
	return (
		<>
			<div className={styles.screen}>
				<header className={styles.greeting}>
					<PimMark />
					<div>
						<h1>{t(greeting(new Date().getHours()))}</h1>
						<p>{counts.length > 0 ? counts.join(", ") : live ? t("allQuiet") : " "}</p>
					</div>
					<button aria-label={t("more")} className={styles.icon} onClick={() => sheet.open("more")} type="button">
						<PersonIcon />
					</button>
				</header>
				{waiting.length === 0 ? null : (
					<Section title={t("needsYou")}>
						{waiting.map((row) => (
							<QuestionCard key={row.request} row={row} />
						))}
					</Section>
				)}
				{working.length === 0 ? null : (
					<Section title={t("working")}>
						{working.map((session) => (
							<WorkingRow key={session.id} session={session} />
						))}
					</Section>
				)}
				<Rows sessions={fresh.slice(0, SHOWN)} title={t("newAnswers")} />
				<Rows sessions={pinned} title={t("pinned")} />
				<Spaces />
				{next.length === 0 ? null : (
					<Section title={t("nextSteps")}>
						<ul className={styles.list}>
							{next.map((goal) => (
								<NextStep goal={goal} key={goal.id} />
							))}
						</ul>
					</Section>
				)}
			</div>
			<Ask />
			{sheet.isOpen("more") ? <More onClose={sheet.close} /> : null}
		</>
	);
}

function greeting(hour: number) {
	return hour < 5 || hour >= 18 ? "evening" : hour < 12 ? "morning" : "afternoon";
}

export function Section({ title, end, children }: { readonly title: string; readonly end?: ReactNode; readonly children: ReactNode }) {
	return (
		<section className={styles.section}>
			<div className={styles.head}>
				<h2>{title}</h2>
				{end}
			</div>
			{children}
		</section>
	);
}

/** A titled list of sessions; nothing while there are none. */
export function Rows({ title, sessions, mark = true }: { readonly title: string; readonly sessions: readonly Session[]; readonly mark?: boolean }) {
	if (sessions.length === 0) return null;
	return (
		<Section title={title}>
			<ul className={styles.list}>
				{sessions.map((session) => (
					<SessionRow key={session.id} mark={mark} session={session} />
				))}
			</ul>
		</Section>
	);
}

/** The chief, and a card for each space with what goes on in it. */
function Spaces() {
	const { t } = useMessages(messages);
	const { spaces, sessions } = useTree();
	const { chief } = usePim();
	const { href, open } = useGo();
	const sheet = useSheet();
	const own = sessions.find(({ id }) => id === chief);
	const of = (space: WorkspaceId | null) => sessions.filter((it) => (it.space?.id ?? null) === space && it.id !== chief);
	const loose = of(null);
	const card = (id: WorkspaceId | "", name: string, mark: ReactNode, inside: readonly Session[]) => {
		const route = { kind: "space", space: id } as const;
		const count = (status: Session["status"]) => inside.filter((it) => it.status === status).length;
		const [asks, works, fresh] = [count("needs-you"), count("working"), count("unread")];
		const line =
			asks > 0
				? t("needsCount", asks)
				: works > 0
					? t("workingCount", works)
					: fresh > 0
						? t("newCount", fresh)
						: inside.length === 0
							? t("noSessions")
							: t("sessionsCount", inside.length);
		return (
			<a
				className={styles.card}
				data-pim-space={id}
				href={href(route)}
				key={id}
				onClick={(event) => {
					if (event.metaKey || event.ctrlKey) return;
					event.preventDefault();
					open(route);
				}}
			>
				{mark}
				{works > 0 ? <span aria-hidden className={styles.busy} /> : asks + fresh > 0 ? <span aria-hidden className={styles.dot} /> : null}
				<strong>{name}</strong>
				<span>{line}</span>
			</a>
		);
	};
	return (
		<Section
			end={
				<button aria-label={t("newSpace")} className={styles.icon} onClick={() => sheet.open("space")} type="button">
					<AddIcon />
				</button>
			}
			title={t("spaces")}
		>
			{chief === undefined ? null : (
				<button
					className={styles.chief}
					onClick={() => (own === undefined ? sheet.open("chief") : open({ kind: "session", session: own.id }))}
					type="button"
				>
					<PimMark size={32} />
					<span className={styles.words}>
						<strong>{own?.name ?? t("setUpChief")}</strong>
						<span>{t(own === undefined ? "setUpChiefLine" : "chiefLine")}</span>
					</span>
					{own?.status === "working" ? <span aria-hidden className={styles.busy} /> : own?.status === "unread" ? <span aria-hidden className={styles.dot} /> : null}
				</button>
			)}
			<div className={styles.cards}>
				{spaces.map(({ id, name }) => card(id, name, <Glyph seed={id} size={40} />, of(id)))}
				{loose.length === 0 ? null : card("", t("unsorted"), <Glyph seed="unsorted" size={40} />, loose)}
			</div>
			{sheet.isOpen("space") ? <NewSpace onClose={sheet.close} /> : null}
			{sheet.isOpen("chief") ? <NewChief onClose={sheet.close} /> : null}
		</Section>
	);
}

function NewSpace({ onClose }: { readonly onClose: () => void }) {
	const { t } = useMessages(messages);
	const { run, pending, error } = usePimAction();
	const { open } = useGo();
	const [name, setName] = useState("");
	const create = async () => {
		if (name.trim() === "" || pending) return;
		const made = await run((pim, ctx) => pim.makeSpace({ name }, ctx));
		// The new screen takes the open sheet's place in the history.
		if (made.kind === "done") open({ kind: "space", space: made.value });
	};
	return (
		<SheetFrame onClose={onClose} title={t("newSpace")}>
			<div className={styles.sheet}>
			<RowList>
				<InputRow autoFocus label={t("spaceName")} onChange={setName} onSubmit={() => void create()} value={name} />
			</RowList>
			<ErrorLine text={error} />
			<Button disabled={name.trim() === "" || pending} onClick={() => void create()}>
				{t("create")}
			</Button>
			</div>
		</SheetFrame>
	);
}

function NewChief({ onClose }: { readonly onClose: () => void }) {
	const { t } = useMessages(messages);
	const { spaces } = useTree();
	const { refresh } = usePim();
	const { run, pending, error } = usePimAction();
	const { open } = useGo();
	const [out, setOut] = useState<ReadonlySet<string>>(new Set());
	const make = async () => {
		const chosen = spaces.filter(({ id }) => !out.has(id)).map(({ id }) => id);
		const made = await run((pim, ctx) => pim.setChief({ spaces: chosen }, ctx));
		if (made.kind !== "done") return;
		refresh();
		open({ kind: "session", session: made.value });
	};
	return (
		<SheetFrame onClose={onClose} title={t("setUpChief")}>
			<div className={styles.sheet}>
			<RowNote>{t("chiefText")}</RowNote>
			<RowList>
				{spaces.map(({ id, name }) => (
					<CheckRow
						checked={!out.has(id)}
						key={id}
						label={name}
						onChange={(on) => setOut((before) => new Set(on ? [...before].filter((it) => it !== id) : [...before, id]))}
					/>
				))}
			</RowList>
			<RowNote>{t("chiefCost")}</RowNote>
			<ErrorLine text={error} />
			<Button disabled={pending} onClick={() => void make()}>
				{t("chiefGo")}
			</Button>
			</div>
		</SheetFrame>
	);
}

/** Everything Pim leaves to Pi Roam's own pages. */
function More({ onClose }: { readonly onClose: () => void }) {
	const { t } = useMessages(messages);
	const { pi } = useTree();
	const { open } = useGo();
	const links = useLinks();
	const alerts = useAlerts();
	const me = useModalRouteHref()(MeModalRoute);
	const target = pi === null ? undefined : ({ kind: "workspace", workspace: pi } as const);
	return (
		<RowSheet Icon={HomeIcon} line={location.host} onClose={onClose} title={t("app")}>
			{() => (
				<RowList>
					{alerts.state === "none" ? null : (
						<SwitchRow
							checked={alerts.state === "on"}
							description={t(alerts.state === "blocked" ? "alertsBlocked" : "alertsLine")}
							disabled={alerts.busy || alerts.state === "blocked"}
							label={t("alerts")}
							onChange={(on) => void alerts.turn(on)}
						/>
					)}
					<ErrorLine text={alerts.error} />
					<ValueRow Icon={PersonIcon} href={me} label={t("account")} />
					{target === undefined ? null : (
						<>
							<ValueRow Icon={SettingsIcon} href={links.href(target, { kind: "settings" })} label={t("piSettings")} />
							<ValueRow Icon={CodeIcon} href={links.href(target, { kind: "app", app: CodingApp })} label={t("everything")} />
						</>
					)}
					<ValueRow Icon={ArchiveIcon} label={t("archived")} onChoose={() => open({ kind: "archived" })} />
					<ValueRow Icon={DownloadIcon} label={t("install")} onChoose={() => location.assign(iosPlugin.route("phone"))} />
				</RowList>
			)}
		</RowSheet>
	);
}

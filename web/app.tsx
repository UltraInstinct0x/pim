// Pim's frame: which screen shows, the tabs at the foot, and what every screen shares, held for as long as Pim shows
// (the live tree, the questions, the goals), so a screen draws at once.

import type { SessionId } from "@earendil-works/pi-roam/v1";
import {
	type AppProps,
	TaskAltIcon,
	HomeIcon,
	MoreHorizIcon,
	PageConnection,
	useMessages,
	useRegistry,
	useSheet,
	ViewAgendaIcon,
} from "@earendil-works/pi-roam/v1/web";
import { useChrome } from "@earendil-works/pi-roam/v1/web/chrome";
import { SessionFrame } from "@earendil-works/pi-roam/v1/web/coding";
import { type ComponentType, useEffect, useMemo, useState } from "react";
import { messages } from "../messages.ts";
import { useAlertTaps } from "./alerts.ts";
import { BackButton, useBack } from "./bar.tsx";
import { GoContext, useGo } from "./go.ts";
import { DocumentScreen, Goals, GoalScreen } from "./goals.tsx";
import { Home } from "./home.tsx";
import { All, ArchivedScreen, SpaceScreen } from "./lists.tsx";
import styles from "./pim.module.css";
import { PimContext, usePimData } from "./pim.ts";
import { useWaiting } from "./questions.tsx";
import type { PimRoute } from "./route.ts";
import { SessionMenu } from "./sessions.tsx";
import { TreeContext, useLiveTree, useTree } from "./tree.ts";

export function PimAppView({ focus, route }: AppProps<PimRoute>) {
	// Pim draws the whole page: Pi's own bar would be a second one.
	useChrome(false);
	const tree = useLiveTree();
	const pim = usePimData(tree);
	const waiting = useWaiting();
	useAlertTaps(waiting.length);
	const { go, replace } = route;
	const moves = useMemo(() => ({ go: (to: PimRoute) => go(to), replace: (to: PimRoute) => replace(to) }), [go, replace]);
	// Opened on a session or a space from elsewhere in Pi ("Open in"): shown as Pim's own screen of it.
	const at = focus?.kind === "workspace" ? focus.workspace : undefined;
	const value: PimRoute =
		at === undefined || route.value.kind !== "home" || at === tree.pi
			? route.value
			: tree.spaces.some(({ id }) => id === at)
				? { kind: "space", space: at }
				: { kind: "session", session: at as unknown as SessionId };
	const tabs = value.kind === "home" || value.kind === "goals" || value.kind === "all";
	return (
		<TreeContext.Provider value={tree}>
			<PimContext.Provider value={pim}>
				<GoContext.Provider value={moves}>
					<div className={styles.app} data-pim={value.kind}>
						<Connection />
						<main className={styles.main} data-opened={tabs ? undefined : ""} key={tabs ? "tabs" : JSON.stringify(value)}>
							{value.kind === "home" ? (
								<Home waiting={waiting} />
							) : value.kind === "goals" ? (
								<Goals />
							) : value.kind === "all" ? (
								<All />
							) : value.kind === "archived" ? (
								<ArchivedScreen />
							) : value.kind === "space" ? (
								<SpaceScreen space={value.space} />
							) : value.kind === "session" ? (
								<SessionScreen session={value.session} />
							) : value.kind === "goal" ? (
								<GoalScreen document={value.document} workspace={value.workspace} />
							) : (
								<DocumentScreen
									document={value.document}
									onPiece={(piece, how) => (how === "push" ? go(value, piece) : replace(value, piece))}
									piece={route.inner}
									workspace={value.workspace}
								/>
							)}
						</main>
						{tabs ? <Tabs shown={value.kind} waiting={waiting.length} /> : null}
					</div>
				</GoContext.Provider>
			</PimContext.Provider>
		</TreeContext.Provider>
	);
}

function Tabs({ shown, waiting }: { readonly shown: string; readonly waiting: number }) {
	const { t } = useMessages(messages);
	const { href, open, replace } = useGo();
	const tab = (kind: "home" | "goals" | "all", Icon: ComponentType) => (
		<a
			aria-current={shown === kind ? "page" : undefined}
			href={href({ kind })}
			onClick={(event) => {
				if (event.metaKey || event.ctrlKey) return;
				event.preventDefault();
				if (shown === kind) document.querySelector(`.${styles.screen}`)?.scrollTo({ top: 0, behavior: "smooth" });
				// A tab is a place, not a step: Back from any of them leads to Home, then out.
				else if (shown === "home") open({ kind });
				else replace({ kind });
			}}
		>
			<Icon />
			{kind === "home" && waiting > 0 ? <b>{waiting}</b> : null}
			<span>{t(kind)}</span>
		</a>
	);
	return (
		<nav className={styles.tabs}>
			{tab("home", HomeIcon)}
			{tab("goals", TaskAltIcon)}
			{tab("all", ViewAgendaIcon)}
		</nav>
	);
}

/** A session: Pi's own frame of it (its chat, agents, files, widgets), with a way back and Pim's menu. */
function SessionScreen({ session }: { readonly session: SessionId }) {
	const { t } = useMessages(messages);
	const { sessions } = useTree();
	const back = useBack();
	const sheet = useSheet();
	const row = sessions.find(({ id }) => id === session);
	return (
		<div className={styles.session}>
			<BackButton />
			<button aria-label={t("more")} className={styles.icon} disabled={row === undefined} onClick={() => sheet.open("menu")} type="button">
				<MoreHorizIcon />
			</button>
			<SessionFrame session={session} />
			{sheet.isOpen("menu") && row !== undefined ? <SessionMenu onClose={sheet.close} onGone={back} session={row} /> : null}
		</div>
	);
}

/** Says so when the Mac can't be reached; a short break is nobody's business. */
function Connection() {
	const { t } = useMessages(messages);
	const state = useRegistry(PageConnection);
	const away = state !== undefined && state !== "connected";
	const [late, setLate] = useState<"no" | "yes" | "long">("no");
	useEffect(() => {
		if (!away) return setLate("no");
		const timers = [setTimeout(() => setLate("yes"), 2_000), setTimeout(() => setLate("long"), 12_000)];
		return () => timers.forEach(clearTimeout);
	}, [away]);
	return (
		<div aria-live="polite" className={styles.connection}>
			{late === "no" ? null : <p>{t(late === "yes" ? "connecting" : "offline")}</p>}
		</div>
	);
}

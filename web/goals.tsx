// Goals: documents with checkboxes, wherever they live. A step is checked off here or by an agent; both write the same
// document.

import { DocumentKind } from "@earendil-works/pi-roam/v1/markdown-documents";
import {
	CheckIcon,
	ErrorLine,
	HostedView,
	NotAvailable,
	useAction,
	useMessages,
	useThing,
} from "@earendil-works/pi-roam/v1/web";
import { idOf, type ThingId, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import { useCallback, useEffect, useState } from "react";
import type { Goal } from "../contract.ts";
import { messages } from "../messages.ts";
import { type Line, linesOf } from "../steps-of.ts";
import { useGo } from "./go.ts";
import { Glyph } from "./marks.tsx";
import { Bar } from "./bar.tsx";
import styles from "./pim.module.css";
import { usePim, usePimAction } from "./pim.ts";
import { useTree } from "./tree.ts";

export function Goals() {
	const { t } = useMessages(messages);
	const { goals } = usePim();
	return (
		<div className={styles.screen}>
			<header className={styles.title}>
				<h1>{t("goals")}</h1>
			</header>
			{goals === undefined ? (
				<Waiting />
			) : goals.length === 0 ? (
				<p className={styles.empty}>{t("emptyGoals")}</p>
			) : (
				<ul className={styles.list}>
					{goals.map((goal) => (
						<GoalRow goal={goal} key={goal.id} />
					))}
				</ul>
			)}
		</div>
	);
}

/** Rows to come. */
export function Waiting() {
	return (
		<div aria-hidden className={styles.skeleton}>
			<i />
			<i />
			<i />
		</div>
	);
}

function GoalRow({ goal }: { readonly goal: Goal }) {
	const { t } = useMessages(messages);
	const { href, open } = useGo();
	const route = { kind: "goal", workspace: goal.workspace, document: goal.id } as const;
	return (
		<li className={styles.item}>
			<a
				className={styles.row}
				data-pim-goal={goal.id}
				href={href(route)}
				onClick={(event) => {
					if (event.metaKey || event.ctrlKey) return;
					event.preventDefault();
					open(route);
				}}
			>
				<Ring done={goal.done} total={goal.total} />
				<span className={styles.words}>
					<span className={styles.name}>{goal.name}</span>
					<span className={styles.line}>{goal.next?.text ?? t("allDone")}</span>
				</span>
				<span className={styles.end}>{goal.place === null ? null : <Glyph seed={goal.place.id} size={20} />}</span>
			</a>
		</li>
	);
}

function Ring({ done, total }: { readonly done: number; readonly total: number }) {
	return (
		<svg aria-hidden className={styles.ring} height="28" viewBox="0 0 28 28" width="28">
			<circle cx="14" cy="14" r="11" />
			<circle cx="14" cy="14" pathLength={total} r="11" strokeDasharray={`${done} ${total}`} transform="rotate(-90 14 14)" />
		</svg>
	);
}

/** A goal's next step on Home, checked off right there. */
export function NextStep({ goal }: { readonly goal: Goal }) {
	const { open } = useGo();
	const { refresh } = usePim();
	const { run, error } = usePimAction();
	const [checked, setChecked] = useState(false);
	const { next } = goal;
	if (next === null) return null;
	const check = async () => {
		setChecked(true);
		const done = await run((pim, ctx) => pim.step({ workspace: goal.workspace, document: goal.id, ...next, done: true }, ctx));
		if (done.kind === "done") refresh();
		setTimeout(() => setChecked(false), done.kind === "done" ? 1_500 : 0);
	};
	return (
		<li className={styles.step}>
			<Box checked={checked} label={next.text} onChange={() => void check()} />
			<button className={styles.words} onClick={() => open({ kind: "goal", workspace: goal.workspace, document: goal.id })} type="button">
				<span className={styles.name} data-done={checked || undefined}>
					{next.text}
				</span>
				<span className={styles.line}>{goal.name}</span>
			</button>
			<ErrorLine text={error} />
		</li>
	);
}

function Box({ checked, label, onChange }: { readonly checked: boolean; readonly label: string; readonly onChange: () => void }) {
	return (
		<button aria-checked={checked} aria-label={label} className={styles.box} onClick={onChange} role="checkbox" type="button">
			<span className={styles.check} data-on={checked || undefined}>
				{checked ? <CheckIcon /> : null}
			</span>
		</button>
	);
}

const TEXT = ["text"] as const;

/** One goal: its steps to check off, live while agents work on it. */
export function GoalScreen({ workspace, document }: { readonly workspace: WorkspaceId; readonly document: ThingId }) {
	const { t } = useMessages(messages);
	const { open } = useGo();
	const { goals, refresh } = usePim();
	const { sessions } = useTree();
	const goal = goals?.find(({ id }) => id === document);
	const thing = idOf(DocumentKind, { thing: document, kind: DocumentKind.name } as Parameters<typeof idOf>[1]) as never;
	const hold = useThing(DocumentKind, workspace, thing, TEXT);
	const held = hold.kind === "ready" ? hold.held : undefined;
	const log = held?.data.text;
	const read = held?.can.read;
	const { overlap, error } = useAction(held);
	const { run, error: refused } = usePimAction();
	const [lines, setLines] = useState<readonly Line[]>();
	// The text's log changed: someone wrote. Read whole again.
	useEffect(() => {
		if (read === undefined || log === undefined) return;
		let current = true;
		void overlap((ctx) => read.readText({}, ctx)).then((it) => current && it.kind === "done" && setLines(linesOf(it.value.markdown)));
		return () => {
			current = false;
		};
	}, [read, log, overlap]);
	const toggle = useCallback(
		async (step: Extract<Line, { kind: "step" }>) => {
			const set = (done: boolean) =>
				setLines((before) => before?.map((line) => (line.kind === "step" && line.line === step.line ? { ...line, done } : line)));
			set(!step.done);
			const done = await run((pim, ctx) => pim.step({ workspace, document, line: step.line, text: step.text, done: !step.done }, ctx));
			if (done.kind === "done") refresh();
			else set(step.done);
		},
		[run, refresh, workspace, document],
	);
	const steps = lines?.filter((line) => line.kind === "step") ?? [];
	const done = steps.filter((step) => step.done).length;
	const session = sessions.find(({ id }) => id === goal?.session);
	return (
		<>
			<Bar title={goal?.name ?? ""} />
			<div className={styles.screen} data-under-bar="">
				{hold.kind === "unavailable" ? <NotAvailable /> : null}
				<ErrorLine text={hold.kind === "failed" ? hold.error : (error ?? refused)} />
				{lines === undefined ? (
					hold.kind === "loading" || hold.kind === "ready" ? <Waiting /> : null
				) : (
					<>
						<p className={styles.progress}>
							<Ring done={done} total={steps.length} />
							{t("stepsDone", done, steps.length)}
						</p>
						<ul className={styles.list}>
							{lines.map((line) =>
								line.kind === "heading" ? (
									<li className={styles.head} key={line.line}>
										<h2>{line.text}</h2>
									</li>
								) : (
									<li className={styles.step} key={line.line} style={{ "--depth": line.depth } as never}>
										<Box checked={line.done} label={line.text} onChange={() => void toggle(line)} />
										<button className={styles.words} onClick={() => void toggle(line)} type="button">
											<span className={styles.name} data-done={line.done || undefined}>
												{line.text}
											</span>
										</button>
									</li>
								),
							)}
						</ul>
						<div className={styles.links}>
							<button onClick={() => open({ kind: "document", workspace, document })} type="button">
								{t("openDocument")}
							</button>
							{session === undefined ? null : (
								<button onClick={() => open({ kind: "session", session: session.id })} type="button">
									{t("openSession")}
								</button>
							)}
						</div>
					</>
				)}
			</div>
		</>
	);
}

/** Its whole document, in Pi's own view of it. */
export function DocumentScreen({
	workspace,
	document,
	piece,
	onPiece,
}: {
	readonly workspace: WorkspaceId;
	readonly document: ThingId;
	readonly piece: readonly string[];
	readonly onPiece: (piece: readonly string[], how: "push" | "replace") => void;
}) {
	const { goals } = usePim();
	return (
		<>
			<Bar title={goals?.find(({ id }) => id === document)?.name ?? ""} />
			<div className={styles.hosted}>
				<HostedView onPiece={onPiece} piece={piece} target={{ kind: "thing", workspace, thing: document }} />
			</div>
		</>
	);
}

// What waits for the person, answered right there: a question with choices as buttons, everything else in Pi's own form
// for it.

import { Question, Request, RequestInbox, type RequestInboxPage, type Static } from "@earendil-works/pi-roam/v1";
import { ErrorLine, RequestSheet, SheetFrame, useAction, useHeld, useMessages, useRequest, useSheet } from "@earendil-works/pi-roam/v1/web";
import { useEffect, useMemo, useState } from "react";
import { messages } from "../messages.ts";
import { useGo } from "./go.ts";
import { Glyph } from "./marks.tsx";
import styles from "./pim.module.css";
import { useTree } from "./tree.ts";

export type Waiting = Static<typeof RequestInboxPage>["rows"][number];

const REVISION = ["revision"] as const;
const NONE = {} as const;
const NO_READ = [] as const;

/** Beyond that Pi's own Inbox is the place. */
const LIMIT = 50;

/** What waits, the longest waiting first; read again at each change. */
export function useWaiting(): readonly Waiting[] {
	const hold = useHeld(RequestInbox, NONE, REVISION);
	const held = hold.kind === "ready" ? hold.held : undefined;
	const revision = held?.data.revision;
	const { overlap } = useAction(held);
	const [rows, setRows] = useState<readonly Waiting[]>([]);
	useEffect(() => {
		if (held === undefined || revision === undefined) return;
		let current = true;
		void overlap((ctx) => held.plain.actionablePage({ limit: LIMIT }, ctx)).then((read) => {
			if (current && read.kind === "done") setRows([...read.value.rows].sort((a, b) => a.raisedAt - b.raisedAt));
		});
		return () => {
			current = false;
		};
	}, [held, revision, overlap]);
	return rows;
}

export function QuestionCard({ row }: { readonly row: Waiting }) {
	const { t } = useMessages(messages);
	const { open } = useGo();
	const { sessions } = useTree();
	const sheet = useSheet();
	const params = useMemo(() => ({ request: row.request }), [row.request]);
	const hold = useHeld(Request, params, NO_READ);
	const respond = hold.kind === "ready" ? hold.held.can.respond : undefined;
	const { run, pending, error } = useAction(respond);
	const { question, choices } = (row.type === Question.name ? row.input : {}) as { question?: string; choices?: readonly string[] };
	const session = sessions.find(({ id }) => id === row.conversation?.session);
	return (
		<article className={styles.question} data-pim-question={row.request}>
			<button
				className={styles.asker}
				disabled={session === undefined}
				onClick={() => (session === undefined ? undefined : open({ kind: "session", session: session.id }))}
				type="button"
			>
				<Glyph seed={session?.space?.id ?? session?.id ?? row.request} size={16} />
				<span>{session === undefined ? row.place : [session.space?.name, session.name].filter((it) => it !== undefined).join(" · ")}</span>
			</button>
			<h3>{question ?? row.description}</h3>
			{row.why === "" ? null : <p>{row.why}</p>}
			<div className={styles.choices}>
				{choices !== undefined && row.canAnswer ? (
					choices.map((choice) => (
						<button
							disabled={pending || respond === undefined}
							key={choice}
							onClick={() => void run((ctx) => respond?.answer({ answer: { text: choice } }, ctx))}
							type="button"
						>
							{choice}
						</button>
					))
				) : (
					<button onClick={() => sheet.open("form")} type="button">
						{t("answerInPi")}
					</button>
				)}
			</div>
			<ErrorLine text={error} />
			{sheet.isOpen("form") ? (
				<SheetFrame onClose={sheet.close} title={row.place}>
					<Form row={row} />
				</SheetFrame>
			) : null}
		</article>
	);
}

/** Pi's own form for a request. */
function Form({ row }: { readonly row: Waiting }) {
	return <RequestSheet state={useRequest(row.request)} />;
}

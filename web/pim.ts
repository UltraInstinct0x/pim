// The page's hold of Pim's server side, and what it answers: the goals and the chief, read again when sessions change.

import type { SessionId } from "@earendil-works/pi-roam/v1";
import { type Result, useAction, useHeld } from "@earendil-works/pi-roam/v1/web";
import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import { type Goal, Pim } from "../contract.ts";
import type { Tree } from "./tree.ts";

const NO_READ = [] as const;
const NONE = {} as const;

export type PimData = {
	/** `undefined` until read. */
	readonly goals: readonly Goal[] | undefined;
	/** The person's chief; `null`: none, `undefined`: not known yet. */
	readonly chief: SessionId | null | undefined;
	/** Reads both again. */
	readonly refresh: () => void;
};

export const PimContext = createContext<PimData>({ goals: undefined, chief: undefined, refresh: () => undefined });

export function usePim(): PimData {
	return useContext(PimContext);
}

/** Pim's server side, once held. */
export function usePimHold() {
	const hold = useHeld(Pim, NONE, NO_READ);
	return hold.kind === "ready" ? hold.held : undefined;
}

type Calls = NonNullable<ReturnType<typeof usePimHold>>["plain"];
type Context = Parameters<Calls["chief"]>[0];

/** Calls on Pim's server side: `run` answers how it went and never throws, `error` is the last refusal's words. */
export function usePimAction() {
	const held = usePimHold();
	const { overlap, error, pending } = useAction(held);
	const run = useCallback(
		<T>(call: (pim: Calls, ctx: Context) => Promise<T>): Promise<Result<T>> =>
			held === undefined ? Promise.resolve({ kind: "busy" }) : overlap((ctx) => call(held.plain, ctx)),
		[held, overlap],
	);
	return { run, error, pending, ready: held !== undefined };
}

export function usePimData(tree: Tree): PimData {
	const { run, ready } = usePimAction();
	const [goals, setGoals] = useState<readonly Goal[]>();
	const [chief, setChief] = useState<SessionId | null>();
	const [asked, setAsked] = useState(0);
	const refresh = useCallback(() => setAsked((before) => before + 1), []);
	// A run that ended may have made or checked a goal; a session made or archived may be the chief.
	const working = tree.sessions.filter(({ status }) => status === "working").length;
	const version = `${tree.live} ${tree.sessions.length} ${working} ${asked}`;
	useEffect(() => {
		if (!ready || !version.startsWith("true")) return;
		let current = true;
		void run((pim, ctx) => pim.chief(ctx)).then((it) => current && setChief(it.kind === "done" ? it.value : null));
		void run((pim, ctx) => pim.goals(ctx)).then((it) => current && setGoals((before) => (it.kind === "done" ? it.value : (before ?? []))));
		return () => {
			current = false;
		};
	}, [ready, run, version]);
	return useMemo(() => ({ goals, chief, refresh }), [goals, chief, refresh]);
}

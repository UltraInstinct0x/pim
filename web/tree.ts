// The person's spaces and sessions, live: Pi's own lists of what is below each place, held for as long as Pim shows.
// The last ones are kept on the device, so the next start draws them at once and the live ones take over.

import { type ChildRow, PI_WORKSPACE, type SessionId, sessionOf, Workspace, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import { SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import { plugin, useHeldEach, usePageSlot, useWorkspace } from "@earendil-works/pi-roam/v1/web";
import { markOf, reasonOf } from "@earendil-works/pi-roam/v1/web/sessions";
import { createContext, useContext, useEffect, useMemo, useState } from "react";
import { Pinned } from "./pinned.ts";

export type Space = { readonly id: WorkspaceId; readonly name: string };

export type Session = {
	readonly id: SessionId;
	readonly name: string;
	/** The space it is in; `null`: right below Pi. */
	readonly space: Space | null;
	readonly touchedAt: number;
	readonly status: "needs-you" | "failed" | "working" | "unread" | "idle";
	/** Why it failed, in a few words. */
	readonly reason: string | null;
	readonly pinned: boolean;
	/** Its main conversation, once it has one of its own. */
	readonly main: string | null;
};

export type Tree = {
	/** Pi's own id, once known. */
	readonly pi: WorkspaceId | null;
	readonly spaces: readonly Space[];
	/** The newest first. */
	readonly sessions: readonly Session[];
	/** What shows is live, not the last visit's. */
	readonly live: boolean;
};

const EMPTY: Tree = { pi: null, spaces: [], sessions: [], live: false };

/** How many sessions the next start may draw before the live ones are here. */
const KEPT = 60;

const kept = plugin("khosla.ios").pageSlot<Tree>("tree", {
	initial: EMPTY,
	stored: {
		version: 1,
		parse: (value) => {
			const tree = value as Partial<Tree> | null;
			return Array.isArray(tree?.spaces) && Array.isArray(tree?.sessions) ? ({ ...EMPTY, ...tree, live: false } as Tree) : undefined;
		},
	},
});

const ROOT = ["info", "children"] as const;
const CHILDREN = ["children"] as const;
const NO_IDS: readonly WorkspaceId[] = [];

/** The live tree: one hold per place, added level by level as the places show. */
export function useLiveTree(): Tree {
	const root = useWorkspace(PI_WORKSPACE, ROOT);
	const [ids, setIds] = useState(NO_IDS);
	const params = useMemo(() => ids.map((workspace) => ({ workspace })), [ids]);
	const holds = useHeldEach(Workspace, params, CHILDREN);
	const top = root.kind === "ready" ? root.held.data : undefined;
	const tree = useMemo(() => {
		if (top === undefined) return undefined;
		const below = new Map(ids.map((id, index) => [id, holds[index]]));
		const spaces: Space[] = [];
		const sessions: Session[] = [];
		const places: WorkspaceId[] = [];
		let live = true;
		const walk = (rows: readonly ChildRow[], space: Space | null) => {
			for (const row of rows) {
				if (row.kind === SessionWorkspace.name) {
					const session = sessionRow(row, space);
					if (session !== undefined) sessions.push(session);
				} else if (!row.leaf) {
					const here = { id: row.workspace, name: row.name };
					// An inert place only leads to one the person is in: walked, not shown.
					if (row.presence.kind === "present") spaces.push(here);
					places.push(row.workspace);
					const hold = below.get(row.workspace);
					if (hold?.kind === "ready") walk(hold.held.data.children.rows, here);
					else if (hold === undefined || hold.kind === "loading") live = false;
				}
			}
		};
		walk(top.children.rows, null);
		spaces.sort((a, b) => a.name.localeCompare(b.name));
		sessions.sort((a, b) => b.touchedAt - a.touchedAt);
		return { tree: { pi: top.info.workspace, spaces, sessions, live }, places };
	}, [top, ids, holds]);
	const places = tree?.places;
	// Another level showed (or one went): held from now on.
	if (places !== undefined && places.join() !== ids.join()) setIds(places);
	const [last, keep] = usePageSlot(kept);
	const now = tree?.tree;
	useEffect(() => {
		if (now?.live !== true) return;
		// At most every few seconds: a session at work changes its row often.
		const timer = setTimeout(() => keep({ ...now, sessions: now.sessions.slice(0, KEPT) }), 2_000);
		return () => clearTimeout(timer);
	}, [now, keep]);
	// A tree still filling shows less than the kept one: the kept one stays until it is whole.
	const [whole, setWhole] = useState(false);
	if (now?.live === true && !whole) setWhole(true);
	return now !== undefined && (whole || now.live || last.sessions.length === 0) ? now : last;
}

function sessionRow({ workspace, name, presence }: ChildRow, space: Space | null): Session | undefined {
	if (presence.kind !== "present") return undefined;
	const { touchedAt, attention, summary, marks } = presence;
	const main = summary?.main;
	return {
		id: sessionOf(workspace),
		name,
		space,
		touchedAt,
		status: attention === "needs-you" ? "needs-you" : markOf(presence),
		reason: reasonOf(presence) ?? null,
		pinned: marks[Pinned] === true,
		main: typeof main === "string" ? main : null,
	};
}

export const TreeContext = createContext<Tree>(EMPTY);

export function useTree(): Tree {
	return useContext(TreeContext);
}

// What Pim's page asks its server: the app itself, and what Pi's own objects don't answer in one call (every goal, the
// chief) or take several steps for (a move, a stop with its subagents). Everything live on the page comes from Pi's own.

import { arr, bool, int, method, nul, obj, Server, SessionId, type Static, str, ThingId, union, WorkspaceId } from "@earendil-works/pi-roam/v1";
import { iosPlugin } from "./plugin.ts";

/** Pim, an app of Pi Roam's drawing the whole page on a phone. */
export const PimApp = iosPlugin.app("app");

const Place = obj({ id: WorkspaceId, name: str() });

/** An open step: its line in the document, and its words. */
const OpenStep = obj({ line: int({ min: 0 }), text: str() });

/** A document with checkboxes: how far it is, and its next open step. */
export const Goal = obj({
	id: ThingId,
	workspace: WorkspaceId,
	session: union([SessionId, nul()]),
	name: str(),
	place: union([Place, nul()]),
	done: int({ min: 0 }),
	total: int({ min: 0 }),
	next: union([OpenStep, nul()]),
});
export type Goal = Static<typeof Goal>;

const Archived = obj({ id: SessionId, name: str(), parent: WorkspaceId, archivedAt: int({ min: 0 }) });

const Name = str({ min: 1, max: 200 });

/** What the page can't do with one call to Pi's own objects, each as the person holding it. */
export const Pim = iosPlugin.remote("pim", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	state: {},
	methods: {
		goals: method(undefined, arr(Goal)),
		/** Checks a step off, or opens it again, as long as its line still says `text`. */
		step: method(obj({ workspace: WorkspaceId, document: ThingId, line: int({ min: 0 }), text: str({ min: 1 }), done: bool() })),
		chief: method(undefined, union([SessionId, nul()])),
		/** Makes the person's chief, or goes on with the one they have, and lets it work in `spaces`. */
		setChief: method(obj({ spaces: arr(WorkspaceId, { max: 100 }) }), SessionId),
		makeSpace: method(obj({ name: str({ min: 1, max: 60 }) }), WorkspaceId),
		rename: method(obj({ workspace: WorkspaceId, name: Name })),
		pin: method(obj({ session: SessionId, pinned: bool() })),
		/** Moves a session to space `to`; `""`: right below Pi. */
		move: method(obj({ session: SessionId, to: str({ max: 200 }) })),
		archive: method(obj({ session: SessionId })),
		archived: method(undefined, arr(Archived)),
		restore: method(obj({ session: SessionId, parent: WorkspaceId })),
		/** Counts a session as read up to now, so its next answer is a new one also when the person left before it came. */
		seen: method(obj({ session: SessionId })),
		/** What a phone's browser subscribes with. */
		alertsKey: method(undefined, str()),
		/** This phone gets alerts from now on, as long as the sign-in it asks with stands. */
		alertsOn: method(obj({ endpoint: str({ max: 2_000 }), p256dh: str({ max: 200 }), auth: str({ max: 100 }) })),
		alertsOff: method(obj({ endpoint: str({ max: 2_000 }) })),
		/** Stops a session's agent and every subagent of its at work. */
		stop: method(obj({ session: SessionId })),
	},
});

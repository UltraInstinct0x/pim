// `Pim` on the server: the page's calls, each made as the person who holds it, with the same code the iPhone app's
// routes run.

import { type Ctx, contribute, type FacetHost, forbidden, type PiRoamPrincipal, type SessionId, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import { ServerRuntime } from "@earendil-works/pi-roam/v1/server";
import { Alerts } from "./alerts.ts";
import { agentsOf } from "./board.ts";
import { chiefOf, letInto, setChief } from "./chief.ts";
import { type Goal, Pim } from "./contract.ts";
import { documents, setStep } from "./documents.ts";
import { archived, move, pin, rename, restore } from "./manage.ts";
import { archiveSession, home, makeSpace, markRead, stopSession } from "./sessions.ts";

type Caller = Ctx<PiRoamPrincipal>;

/** The person calling, and the sign-in they call with: a phone's alerts end with it. */
function ownOf({ principal }: Caller) {
	if (principal?.kind !== "person" || principal.signIn === undefined) throw forbidden("Sign in on this phone first.");
	return { person: principal.person, signIn: principal.signIn };
}

/** Serves `Pim` on `host`. */
export function servePim(host: FacetHost<PiRoamPrincipal>): void {
	host.serve(Pim, (_params, principal, self) => {
		if (principal.kind !== "person") throw forbidden("pim: a person's own");
		const runtime = self.registry(ServerRuntime);
		const alerts = self.get(Alerts, {});
		const done = async (work: Promise<unknown>) => {
			await work;
			return null;
		};
		/** The person's chief while it is among their sessions: one they archived is none. */
		const chief = async (ctx: Caller) => {
			const [made, { sessions }] = await Promise.all([chiefOf(ctx), home(ctx)]);
			return sessions.some(({ id }) => id === made) ? (made as SessionId) : null;
		};
		return {
			// Cast: `documents` answers Pi's own ids, as plain texts.
			goals: async (ctx) => (await documents(ctx)).documents.filter(({ total }) => total > 0) as Goal[],
			step: ({ workspace, document, ...step }, ctx) => done(setStep(workspace, document, step, ctx)),
			chief: (ctx) => chief(ctx),
			setChief: async ({ spaces }, ctx) => {
				const { sessions } = await home(ctx);
				return (await setChief(spaces, (session) => sessions.some(({ id }) => id === session), ctx)).id as SessionId;
			},
			makeSpace: async ({ name }, ctx) => {
				const { id } = await makeSpace(name.trim(), runtime.value.home, ctx);
				// The chief works in every space made here, as in those it was let into.
				const mine = await chief(ctx);
				if (mine !== null) await letInto(id, mine, ctx);
				return id;
			},
			rename: ({ workspace, name }, ctx) => done(rename(workspace, name.trim(), ctx)),
			pin: ({ session, pinned }, ctx) => done(pin(session, pinned, ctx)),
			move: ({ session, to }, ctx) => done(move(session, to, ctx)),
			archive: ({ session }, ctx) => done(archiveSession(session, ctx)),
			archived: async (ctx) =>
				(await archived(ctx)).sessions.map(({ id, ...row }) => ({ ...row, id: id as unknown as SessionId, parent: row.parent as WorkspaceId })),
			restore: ({ session, parent }, ctx) => done(restore(session, parent, ctx)),
			seen: ({ session }, ctx) => done(markRead(session, Date.now(), ctx)),
			alertsKey: (ctx) => alerts.key(ctx),
			alertsOn: async (phone, ctx) => {
				const { person, signIn } = ownOf(ctx);
				await alerts.put({ ...phone, person, signIn }, ctx);
				await alerts.hello({ endpoint: phone.endpoint, person }, ctx);
				return null;
			},
			alertsOff: ({ endpoint }, ctx) => alerts.remove({ endpoint, person: ownOf(ctx).person }, ctx),
			stop: ({ session }, ctx) => {
				const working = async () => {
					const { agents } = await agentsOf(session, ctx);
					return agents.filter(({ state }) => state === "working").map(({ id }) => id);
				};
				return done(stopSession(session, undefined, working, ctx));
			},
		};
	});
}

// A session's conversation, and the deadline a read or send waits for its worker: shared by reads, sends and file
// attachments so every one of them asks Pi for the same agent and main conversation.

import {
	type Context,
	type Ctx,
	idOf,
	invalid,
	type PiRoamPrincipal,
	type SessionId,
	ThingsList,
	until,
	Workspace,
	type WorkspaceId,
	withAbortSignal,
} from "@earendil-works/pi-roam/v1";
import type { ConversationKey } from "@earendil-works/pi-roam/v1/harness";
import { AgentConversation, AgentKind, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";

/** How long a session's worker may take to start and answer before the request gives up. */
const START_MS = 20_000;

/** Session `session`'s conversation `asked`, else its main one; holding it starts the session's worker. */
export async function feedOf(session: string, asked: string | undefined, ctx: Ctx<PiRoamPrincipal>) {
	const workspace = session as WorkspaceId;
	const { info } = await ctx.get(Workspace, { workspace });
	if (info.value.kind !== SessionWorkspace.name) throw invalid("args", "ios: this is not a session");
	if (asked !== undefined) {
		const conversation = asked as ConversationKey;
		return ctx.get(AgentConversation, { session: session as SessionId, conversation });
	}
	const within = startWithin(ctx);
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, (list) => list.rows.length > 0, within)).rows;
	const agent = await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row!)! });
	const conversation = (await until(agent.main, (key) => key !== null, within))!;
	// Cast: a session is a workspace, by the same id.
	return ctx.get(AgentConversation, { session: session as SessionId, conversation });
}

/** `ctx`, ended after `START_MS`. */
export function startWithin(ctx: Ctx<PiRoamPrincipal>): Context {
	return withAbortSignal(AbortSignal.timeout(START_MS), ctx);
}

// What the iOS app changes about sessions and spaces, each as the person: names, pins, places, the archive, and the
// model a session's agent runs on.

import {
	ArchivedList,
	type Ctx,
	forbidden,
	idOf,
	MyMarks,
	PI_WORKSPACE,
	type PiRoamPrincipal,
	ThingsList,
	until,
	Workspace,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import type { ModelChoice } from "@earendil-works/pi-roam/v1/harness";
import { SessionModels } from "@earendil-works/pi-roam/v1/providers";
import type { ServerRuntime } from "@earendil-works/pi-roam/v1/server";
import { nearestDefaults } from "@earendil-works/pi-roam/v1/server/sessions";
import { AgentKind, SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";

type Caller = Ctx<PiRoamPrincipal>;

/** The coding app's own pin (`Pinned` in its `pins.ts`): a pin here is one in Pi's sidebar. */
export const PINNED = "pi.coding.pinned";

/** Names session or space `workspace` `name`. */
export async function rename(workspace: string, name: string, ctx: Caller): Promise<void> {
	const ref = withTicks(await ctx.get(Workspace, { workspace: workspace as WorkspaceId }), "rename");
	if (ref === undefined) throw forbidden("ios: you may not rename this");
	await ref.setName({ name }, ctx);
}

/** Pins session `session` for the person, or takes the pin off. */
export async function pin(session: string, pinned: boolean, ctx: Caller): Promise<void> {
	const workspace = session as WorkspaceId;
	await (await ctx.get(MyMarks, {})).set({ workspace, row: workspace, mark: PINNED, value: pinned }, ctx);
}

/** Moves session `session` to space `to` (`""`: right below Pi). */
export async function move(session: string, to: string, ctx: Caller): Promise<void> {
	const workspace = session as WorkspaceId;
	const target = (await ctx.get(Workspace, { workspace: to as WorkspaceId })).info.value.workspace;
	const { parent } = (await ctx.get(Workspace, { workspace })).info.value;
	if (parent === target) return;
	const from = parent === null ? undefined : withTicks(await ctx.get(Workspace, { workspace: parent }), "move");
	if (from === undefined) throw forbidden("ios: you may not move this session");
	await from.moveWorkspace({ workspace, to: target }, ctx);
}

/** The newest archived sessions the person may restore. */
export async function archived(ctx: Caller) {
	const ref = await ctx.get(ArchivedList, { workspace: PI_WORKSPACE, screen: "khosla.ios" });
	const { rows } = await until(ref.list, () => true, ctx);
	return {
		sessions: rows
			.filter((row) => row.kind === SessionWorkspace.name)
			.map((row) => ({ id: row.workspace, name: row.name, parent: row.parent, archivedAt: row.archivedAt })),
	};
}

/** Brings archived session `session` back below `parent`. */
export async function restore(session: string, parent: string, ctx: Caller): Promise<void> {
	const ref = withTicks(await ctx.get(Workspace, { workspace: parent as WorkspaceId }), "move");
	if (ref === undefined) throw forbidden("ios: you may not restore this session");
	await ref.archiveWorkspace({ workspace: session as WorkspaceId, archived: false }, ctx);
}

/** The models session `session`'s agent may run on, by provider, and the one it runs on now. */
export async function models(session: string, runtime: ServerRuntime, ctx: Caller) {
	const { agent, main } = await configurable(session, ctx);
	const own = (await until(agent.settings, () => true, ctx)).rows.find((row) => row.conversation === main);
	const current = own?.model ?? agent.model.value;
	return listed(session as WorkspaceId, "own", current, runtime, ctx);
}

/** The models a new session in space `place` (`""`: right below Pi) may run on, and the one it starts with. */
export async function newModels(place: string, runtime: ServerRuntime, ctx: Caller) {
	const ref = await ctx.get(Workspace, { workspace: place as WorkspaceId });
	if (withTicks(ref, "make") === undefined) throw forbidden("ios: you may not start sessions here");
	const { workspace } = ref.info.value;
	const { model } = await runtime.host.root((root) => nearestDefaults(workspace, root), ctx);
	return listed(workspace, "new", model, runtime, ctx);
}

/**
 * The models of a session's own agents, or of a new session's in a workspace. Read as the server, which alone gets the
 * lists merged: whoever calls this let the person in on choosing there.
 */
async function listed(
	workspace: WorkspaceId,
	agents: "own" | "new",
	current: ModelChoice | null,
	runtime: ServerRuntime,
	ctx: Caller,
) {
	const providers = await runtime.host.root(async (root) => {
		const ref = await root.get(SessionModels, { workspace, agents });
		await until(ref.complete, (complete) => complete, root);
		return withTicks(ref, "worker")!.list({}, root);
	}, ctx);
	return {
		current: current === null ? null : { ...current },
		providers: providers.map(({ provider, name, models }) => ({
			id: provider,
			name,
			models: models.map((model) => ({ id: model.model, name: model.name, reasoning: model.reasoning })),
		})),
	};
}

/** Session `session`'s agent runs on `model` from its next request; Pi refuses one not offered there. */
export async function setModel(session: string, model: ModelChoice, ctx: Caller): Promise<void> {
	const { agent, main } = await configurable(session, ctx);
	await agent.setModel({ conversation: main, model }, ctx);
}

/** Session `session`'s agent thing for someone who may configure it, and its main conversation. */
async function configurable(session: string, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, (list) => list.rows.length > 0, ctx)).rows;
	const held = await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row!)! });
	const agent = withTicks(held, "configure");
	if (agent === undefined) throw forbidden("ios: you may not change this session's model");
	return { agent, main: (await until(held.main, (key) => key !== null, ctx))! };
}

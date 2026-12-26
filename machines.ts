// The machines sessions may work on, for the iOS app: which there are, adding a server over SSH or another kind Pi has a
// plugin for, and moving a session. A machine is Pi's own thing: whoever may add or use one there may here.

import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { type Ctx, forbidden, idOf, invalid, mayMake, PI_WORKSPACE, type PiRoamPrincipal, ThingsList, until, Workspace, type WorkspaceId, withTicks } from "@earendil-works/pi-roam/v1";
import { type MachineId, Machines } from "@earendil-works/pi-roam/v1/environments";
import { scanHostKey } from "@earendil-works/pi-roam/v1/server";
import { AgentKind } from "@earendil-works/pi-roam/v1/sessions";
import { SshHost } from "@earendil-works/pi-roam/v1/ssh";

type Caller = Ctx<PiRoamPrincipal>;

/** Where an SSH server is, as typed. */
export type Address = { readonly host: string; readonly user?: string; readonly port?: number };

/** A machine kind of another plugin the app has a form for: one name to type. */
const VAKNA = "khosla.vakna.box";

/** The machines the person sees at space `place`, and which kinds they may add to Pi. */
export async function machines(place: string, ctx: Caller) {
	const workspace = await placeOf(place, ctx);
	const { rows } = await until((await ctx.get(Machines, { workspace })).machines, () => true, ctx);
	const makes = (await ctx.get(Workspace, { workspace: PI_WORKSPACE })).makes?.value;
	const kinds = JSON.stringify(makes ?? []);
	return {
		machines: rows.map(({ machine, name, access, status }) => ({ id: machine, name, usable: access === "use", ready: status === "ready" })),
		adds: [...(makes !== undefined && mayMake(makes, SshHost) ? ["ssh"] : []), ...(kinds.includes(`"${VAKNA}"`) ? ["vakna"] : [])],
	};
}

/** The keys server `address` shows now, with their fingerprints, for the person to compare. */
export async function scan(address: Address, ctx: Caller) {
	const { makes } = await ctx.get(Workspace, { workspace: PI_WORKSPACE });
	// It reaches out from Pi's machine: only for who may add a server there.
	if (makes === undefined || !mayMake(makes.value, SshHost)) throw forbidden("You may not add servers to this Pi.");
	const folder = await mkdtemp(join(tmpdir(), "pim-host-"));
	try {
		const { lines, fingerprints } = await scanHostKey({ ...address, knownHostsFile: join(folder, "known"), hostKeyAlias: "pim" });
		// `<name> <type> <key>`: the type and key are what Pi keeps.
		const keys = lines.map((line) => line.trim().split(/\s+/).slice(1, 3).join(" ")).filter((key) => key.includes(" "));
		if (keys.length === 0) throw new Error("it showed no key");
		return { keys, fingerprints };
	} catch (error) {
		const why = error instanceof Error ? error.message.split("\n", 1)[0] : String(error);
		throw invalid("args", `${address.host} can’t be reached over SSH: ${why}`);
	} finally {
		await rm(folder, { recursive: true, force: true });
	}
}

/** Adds server `address`, its `keys` compared by the person, signed in to with the SSH setup of Pi's machine. */
export async function addServer(name: string, address: Address, keys: readonly string[], ctx: Caller) {
	const input = { address, hostKeys: [...keys], signIn: { kind: "system" } };
	return add(SshHost.name, name, input, ctx);
}

/** Links existing Vakna box `box`, through its plugin. */
export async function addVakna(name: string, box: string, ctx: Caller) {
	return add(VAKNA, name, { box }, ctx);
}

async function add(kind: string, name: string, input: unknown, ctx: Caller) {
	const make = withTicks(await ctx.get(Workspace, { workspace: PI_WORKSPACE }), "make");
	if (make === undefined) throw forbidden("You may not add machines to this Pi.");
	const { thing } = await make.makeThing({ kind: kind as typeof SshHost.name, name, input }, ctx);
	return { id: thing };
}

/** Where session `session`'s agent works: the machine, and the folder there. */
export async function placeOfWork(session: string, ctx: Caller) {
	const { agent, main } = await agentOf(session, ctx);
	const own = (await until(agent.settings, () => true, ctx)).rows.find((row) => row.conversation === main);
	return { location: own?.location ?? agent.location.value };
}

/** Moves session `session`'s agent to `folder` on `machine`. */
export async function moveWork(session: string, machine: string, folder: string, ctx: Caller): Promise<void> {
	const { agent, main } = await agentOf(session, ctx);
	const configure = withTicks(agent, "configure");
	if (configure === undefined) throw forbidden("You may not move this session.");
	await configure.moveLocation({ conversation: main, location: { machine: machine as MachineId, folder } }, ctx);
}

async function agentOf(session: string, ctx: Caller) {
	const workspace = session as WorkspaceId;
	const things = await ctx.get(ThingsList, { workspace, kind: AgentKind.name, from: "" });
	const [row] = (await until(things.list, (list) => list.rows.length > 0, ctx)).rows;
	const agent = await ctx.get(AgentKind.contract, { workspace, thing: idOf(AgentKind, row!)! });
	return { agent, main: (await until(agent.main, (key) => key !== null, ctx))! };
}

async function placeOf(place: string, ctx: Caller): Promise<WorkspaceId> {
	return (await ctx.get(Workspace, { workspace: place as WorkspaceId })).info.value.workspace;
}

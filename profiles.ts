// The Agent Profiles plugin's public contract, as this plugin reads and binds it: a copy of ruter.agent-profiles'
// contract.ts (MIT, version 1) for the records Pim uses. Chord binds contracts by name, version and fingerprint,
// never by module identity, so these declarations have the same fingerprints as the plugin's own and a session
// started in Pim gets the same profile snapshot as the plugin's start screen. When the plugin isn't installed, or
// its contract changes, Pim still starts sessions: a profile is a binding, not a hard dependency.

import {
	admin,
	arr,
	bool,
	type Ctx,
	editor,
	forbidden,
	idOf,
	int,
	invalid,
	isChordError,
	method,
	nul,
	obj,
	oneOf,
	opt,
	type PiRoamPrincipal,
	plugin,
	Server,
	SessionId,
	type Static,
	str,
	ThingId,
	ThingsList,
	union,
	until,
	viewer,
	type WorkspaceId,
	withTicks,
} from "@earendil-works/pi-roam/v1";
import { AgentTools, ConversationKey, ModelChoice, ThinkingLevel } from "@earendil-works/pi-roam/v1/harness";
import type { ProviderRows } from "@earendil-works/pi-roam/v1/providers";
import { ROOT_MAIN } from "@earendil-works/pi-roam/v1/sessions";

type Caller = Ctx<PiRoamPrincipal>;

const profilesPlugin = plugin("ruter.agent-profiles");
const profileTitle = "Agent Profiles";
const messages = profilesPlugin.messages({
	en: {
		tickRead: "View agent profiles",
		tickUse: "Use agent profiles",
		tickEdit: "Edit agent profiles",
	},
});

/** A profile preset, as ruter.agent-profiles stores it (`ProfileSchema`). */
export const ProfileSchema = obj({
	id: str({ max: 64, pattern: "^[a-z][a-z0-9_-]{0,63}$" }),
	name: str({ min: 1, max: 80 }),
	description: str({ max: 500 }),
	rolePrompt: str({ min: 1, max: 24000 }),
	model: opt(obj({ provider: str({ min: 1, max: 200 }), model: str({ min: 1, max: 200 }) })),
	thinking: opt(ThinkingLevel),
	main: bool(),
	subagent: bool(),
	context: oneOf("fresh", "fork"),
	tools: opt(arr(str({ min: 1, max: 128 }), { max: 128 })),
	policy: oneOf("allow-switch", "prefer-fresh", "fresh-only"),
	enabled: bool(),
});
export type Profile = Static<typeof ProfileSchema>;

const Profiles = arr(ProfileSchema, { max: 100 });
const DefaultId = str({ max: 64 });
const editors = { people: editor, agents: admin } as const;

/** The profile catalog thing kind (`ruter.agent-profiles.profiles`). */
export const ProfilesKind = profilesPlugin.thing("profiles", {
	implements: AgentTools,
	version: 1,
	make: { atLeast: editors },
	override: true,
	state: { profiles: Profiles, defaultId: DefaultId },
	methods: {
		setProfiles: method(
			obj({
				profiles: Profiles,
				expected: opt(Profiles),
				defaultId: opt(DefaultId),
				expectedDefaultId: opt(DefaultId),
			}),
			nul(),
		),
	},
	ticks: {
		read: { label: messages.message("tickRead"), gives: ["profiles", "defaultId"], atLeast: viewer },
		use: { label: messages.message("tickUse"), for: "agents", gives: ["read"], atLeast: viewer },
		edit: { label: messages.message("tickEdit"), gives: ["read", "setProfiles"], atLeast: editors },
	},
	input: obj({ profiles: opt(Profiles), defaultId: opt(DefaultId) }),
	seed: { name: profileTitle, input: {} },
});

const profileOrNull = union([ProfileSchema, nul()]);
const modelOrNull = union([ModelChoice, nul()]);
const fields = {
	conversation: ConversationKey,
	profile: profileOrNull,
	baseline: modelOrNull,
	revision: int({ min: 0 }),
};
const Binding = obj({
	...fields,
	history: arr(obj({ at: int({ min: 0 }), name: str({ max: 80 }) }), { max: 50 }),
});
const SwitchProfile = obj({ ...fields, model: opt(modelOrNull), confirmFresh: opt(bool()) });

/** A session's profile bindings (`ruter.agent-profiles.session-bindings`). */
export const SessionBindings = profilesPlugin.remote("session-bindings", {
	version: 1,
	params: { session: SessionId },
	hostAddress: () => Server(),
	admission: obj({ agentThing: ThingId }),
	state: { bindings: arr(Binding) },
	methods: { switchProfile: method(SwitchProfile, nul()) },
	ticks: { edit: { gives: ["switchProfile"] } },
});

/** The catalog the person's session will inherit, or `undefined` when no profile is visible there. */
type Catalog = { readonly profiles: readonly Profile[]; readonly defaultId: string };

/** The nearest profile catalog at or above `workspace`, as the plugin's own list reads it (nearest shown last). */
async function readCatalog(workspace: WorkspaceId, ctx: Caller): Promise<Catalog | undefined> {
	const things = await ctx.get(ThingsList, { workspace, kind: ProfilesKind.name, from: "" });
	const { rows } = await until(things.list, () => true, ctx);
	const row = rows.findLast((each) => !each.hidden);
	if (row === undefined) return undefined;
	const held = withTicks(await ctx.get(ProfilesKind.contract, { workspace, thing: idOf(ProfilesKind, row)! }), "read");
	if (held === undefined) return undefined;
	return { profiles: held.profiles.value, defaultId: held.defaultId.value };
}

/** The profile `profileId` (or the workspace's default main profile when none is named). */
export async function selectProfile(
	workspace: WorkspaceId,
	profileId: string | undefined,
	ctx: Caller,
): Promise<Profile | undefined> {
	let catalog: Catalog | undefined;
	try {
		catalog = await readCatalog(workspace, ctx);
	} catch (error) {
		// Agent Profiles absent, disabled here, or updated beyond this copy: no profile binds; an explicit one is refused.
		if (isChordError(error) && ["unavailable", "forbidden", "contract_mismatch"].includes(error.code)) catalog = undefined;
		else throw error;
	}
	if (catalog === undefined) {
		if (profileId !== undefined) throw invalid("args", "ios: Agent Profiles is not available here");
		return undefined;
	}
	const visible = catalog.profiles.filter((profile) => profile.main && profile.enabled);
	if (profileId !== undefined) {
		const chosen = visible.find((profile) => profile.id === profileId);
		if (chosen === undefined) throw invalid("args", "ios: that agent profile isn't available here");
		return chosen;
	}
	return defaultMain(visible, catalog.defaultId);
}

/** The profile a new session would get by default (never inferred from order: only the configured default). */
function defaultMain(profiles: readonly Profile[], defaultId: string): Profile | undefined {
	return defaultId === "" ? undefined : profiles.find((profile) => profile.id === defaultId && profile.main && profile.enabled);
}

/** The model a new session uses while Session defaults name none: the nearest provider with models, medium level. */
export function firstOffered(rows: readonly ProviderRows[] | undefined): ModelChoice | null {
	const row = rows?.findLast((each) => each.models.length > 0);
	const info = row?.models[0];
	return row === undefined || info === undefined
		? null
		: { provider: row.provider, model: info.model, thinking: "medium" };
}

/** The model a profile asks for, over `current`, checked against the models the workspace offers (as the plugin does). */
export function applyModel(
	profile: Profile,
	current: ModelChoice | null,
	models: readonly ProviderRows[] | undefined,
): ModelChoice | null {
	if (!profile.model && !profile.thinking) return current;
	const next = profile.model ?? current;
	if (!next) throw new Error("Select a model first.");
	if (!models) throw new Error("Models are still loading. Try again in a moment.");
	const provider = models.find((row) => row.provider === next.provider);
	const info = provider?.models.find((model) => model.model === next.model);
	if (!provider || !info) throw new Error(`The model ${next.model} is not available here. Choose another model.`);
	if (!info.reasoning && profile.thinking && profile.thinking !== "off")
		throw new Error("This model does not support thinking levels. Update the profile.");
	return {
		provider: provider.provider,
		model: info.model,
		thinking: info.reasoning ? (profile.thinking ?? current?.thinking ?? "medium") : "off",
	};
}

/** Binds `profile` to a new session's main conversation, exactly as the plugin's start screen does. */
export async function bindProfile(
	session: string,
	profile: Profile,
	baseline: ModelChoice | null,
	ctx: Caller,
): Promise<void> {
	const ref = await ctx.get(SessionBindings, { session: session as SessionId });
	const edit = withTicks(ref, "edit");
	if (edit === undefined) throw forbidden("ios: you may not bind an agent profile to this session");
	await edit.switchProfile({ conversation: ROOT_MAIN, profile, baseline, revision: 0 }, ctx);
}

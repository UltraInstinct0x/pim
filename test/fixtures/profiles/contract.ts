// ruter.agent-profiles' contract (MIT, version 1), for exercising Pim's session start binding without the installed
// plugin. The declarations match profiles.ts and the plugin's own contract.ts, so Chord binds them by name and
// fingerprint exactly as it binds the real plugin.

import {
	admin,
	arr,
	bool,
	editor,
	int,
	method,
	nul,
	obj,
	oneOf,
	opt,
	plugin,
	Server,
	SessionId,
	type Static,
	str,
	ThingId,
	union,
	viewer,
} from "@earendil-works/pi-roam/v1";
import { AgentTools, ConversationKey, ModelChoice, ThinkingLevel } from "@earendil-works/pi-roam/v1/harness";

export const profilesPlugin = plugin("ruter.agent-profiles");
const messages = profilesPlugin.messages({
	en: {
		tickRead: "View agent profiles",
		tickUse: "Use agent profiles",
		tickEdit: "Edit agent profiles",
	},
});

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

export const Profiles = arr(ProfileSchema, { max: 100 });
export const DefaultId = str({ max: 64 });
const editors = { people: editor, agents: admin } as const;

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
	seed: { name: "Agent Profiles", input: {} },
});

const profileOrNull = union([ProfileSchema, nul()]);
const modelOrNull = union([ModelChoice, nul()]);
const fields = {
	conversation: ConversationKey,
	profile: profileOrNull,
	baseline: modelOrNull,
	revision: int({ min: 0 }),
};
export const Binding = obj({
	...fields,
	history: arr(obj({ at: int({ min: 0 }), name: str({ max: 80 }) }), { max: 50 }),
});
export const SwitchProfile = obj({ ...fields, model: opt(modelOrNull), confirmFresh: opt(bool()) });

export const SessionBindings = profilesPlugin.remote("session-bindings", {
	version: 1,
	params: { session: SessionId },
	hostAddress: () => Server(),
	admission: obj({ agentThing: ThingId }),
	state: { bindings: arr(Binding) },
	methods: { switchProfile: method(SwitchProfile, nul()) },
	ticks: { edit: { gives: ["switchProfile"] } },
});

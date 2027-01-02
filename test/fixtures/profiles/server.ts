import {
	allow,
	arr,
	constant,
	defineFacet,
	epochNow,
	keyed,
	method,
	obj,
	SessionId,
	type ThingId,
} from "@earendil-works/pi-roam/v1";
import { thingServer } from "@earendil-works/pi-roam/v1/server";
import {
	Binding,
	DefaultId,
	profilesPlugin,
	Profiles,
	ProfilesKind,
	SessionBindings,
} from "./contract.ts";
import { testPlugin } from "./plugin.ts";

const profiles = [
	{
		id: "developer",
		name: "Developer",
		description: "Implement features.",
		rolePrompt: "You are a developer.",
		main: true,
		subagent: true,
		context: "fresh" as const,
		policy: "allow-switch" as const,
		enabled: true,
	},
	{
		id: "reviewer",
		name: "Code Reviewer",
		description: "Review the work.",
		rolePrompt: "You are a reviewer.",
		main: true,
		subagent: false,
		context: "fresh" as const,
		policy: "prefer-fresh" as const,
		enabled: true,
	},
];

const Catalog = profilesPlugin.thingValue(ProfilesKind, "catalog", {
	version: 1,
	schema: obj({ profiles: Profiles, defaultId: DefaultId }),
	empty: { profiles, defaultId: "developer" },
});

const Snapshot = obj({ bindings: arr(Binding) });
const Snapshots = profilesPlugin.document("snapshots", {
	version: 1,
	schema: Snapshot,
	keyed: true,
	persist: true,
	initial: () => ({ bindings: [] }),
	checkpointWhen: () => true,
});
const BindingStore = testPlugin.local("binding-store", {
	version: 1,
	params: {},
	members: {
		snapshots: keyed(Snapshot),
		write: method(obj({ session: SessionId, binding: Binding })),
	},
});

export default defineFacet((host) => {
	thingServer(host, ProfilesKind, {
		values: [Catalog],
		making: async (made, ctx) => {
			await Catalog.start(made.thing, { profiles, defaultId: "developer" }, ctx);
		},
		implement: ({ thing, self }) => {
			const catalog = Catalog.at(self, thing);
			return {
				profiles: () => self.derive([catalog.value], ([state]) => state.profiles),
				defaultId: () => self.derive([catalog.value], ([state]) => state.defaultId),
				setProfiles: async ({ profiles: next, defaultId }, ctx) => {
					await catalog.update((state) => ({ profiles: next, defaultId: defaultId ?? state.defaultId }), ctx);
					return null;
				},
			};
		},
	});
	host.serve(BindingStore, (_params, self) => {
		const snapshots = self.document(Snapshots);
		return {
			snapshots,
			write: ({ session, binding }, ctx) =>
				self.tx(async (tx) => {
					const { bindings } = await tx.draft(snapshots, session);
					const index = bindings.findIndex((row) => row.conversation === binding.conversation);
					if (index < 0) bindings.push(binding);
					else bindings[index] = binding;
					return null;
				}, ctx),
		};
	});
	host.serve(
		SessionBindings,
		({ session }, _principal, _admitted, self) => {
			const store = self.get(BindingStore, {});
			const snapshot = store.snapshots.at(session);
			return {
				bindings: self.derive([snapshot], ([value]) => value.bindings),
				switchProfile: async (change, ctx) => {
					const previous = snapshot.value.bindings.find((row) => row.conversation === change.conversation);
					const binding = {
						conversation: change.conversation,
						profile: change.profile,
						baseline: previous?.profile ? previous.baseline : change.baseline,
						revision: (previous?.revision ?? 0) + 1,
						history: [
							...(previous?.history ?? []),
							{ at: epochNow(), name: change.profile?.name ?? "No profile" },
						],
					};
					await store.write({ session, binding }, ctx);
					return null;
				},
			};
		},
		{
			admit: () =>
				constant(allow({ agentThing: "test-agent" as ThingId, granted: ["edit" as const] })),
		},
	);
});

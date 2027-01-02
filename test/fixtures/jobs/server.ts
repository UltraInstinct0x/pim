import { allow, constant, defineFacet, deny, invalid } from "@earendil-works/pi-roam/v1";
import { Fixture, FixtureStore, JobsPage } from "./contract.ts";

export default defineFacet((host) => {
	host.serve(FixtureStore, (_params, self) => {
		const held = self.writable({ jobs: [], bots: [], free: [] });
		return {
			data: self.derive([held], ([data]) => data),
			set: (next) => {
				held.set(next);
				return null;
			},
		};
	});

	host.serve(
		Fixture,
		(_params, _principal, _admitted, object) => {
			const store = object.get(FixtureStore, {});
			return {
				data: object.derive([store.data], ([data]) => data),
				set: (next, ctx) => store.set(next, ctx),
			};
		},
		{
			admit: (_params, principal) => constant(principal.kind === "person" ? allow({}) : deny("People only")),
		},
	);

	host.serve(
		JobsPage,
		(_params, _principal, _admitted, object) => {
			const store = object.get(FixtureStore, {});
			return {
				jobs: object.derive([store.data], ([data]) => data.jobs),
				bots: object.derive([store.data], ([data]) => data.bots),
				free: object.derive([store.data], ([data]) => data.free),
				cancel: ({ id }, ctx) => {
					const data = store.data.value;
					if (!data.jobs.some((job) => job.id === id)) throw invalid("args", "That job is gone");
					return store.set({ ...data, jobs: data.jobs.filter((job) => job.id !== id) }, ctx);
				},
			};
		},
		{
			admit: (_params, principal) => constant(principal.kind === "person" ? allow({}) : deny("People only")),
		},
	);
});

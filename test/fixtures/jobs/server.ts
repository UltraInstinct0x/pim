import { allow, constant, defineFacet, deny, invalid, type Static, untilAborted } from "@earendil-works/pi-roam/v1";
import { setTimeout as sleep } from "node:timers/promises";
import { Fixture, FixtureData, FixtureStore, JobsPage } from "./contract.ts";

type Data = Static<typeof FixtureData>;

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
			// Like howaboua.bots: `shown` starts empty and is filled asynchronously after the object goes live
			// (`onLive` → `visibleTo` → `personMay`). `delay` (0 by default, 0–50 ms in tests) holds that first fill
			// back, so a fresh reference's first state is empty and a route that answers at once misses the data.
			const shown = object.writable<Data>({ jobs: [], bots: [], free: [] });
			object.onLive(async (ctx) => {
				const watch = await store.data.watch(ctx);
				let last = "";
				const next = async (data: Data) => {
					const key = JSON.stringify(data);
					if (key === last) return;
					last = key;
					if ((data.delay ?? 0) > 0)
						await sleep(data.delay ?? 0, undefined, { signal: ctx.abortSignal }).catch(() => undefined);
					if (!ctx.abortSignal?.aborted) shown.set(data);
				};
				watch.start(async (call) => {
					if (call.kind === "value") await next(call.value);
				});
				await next(watch.value);
				try {
					await untilAborted(ctx);
				} finally {
					await watch.stop();
				}
			});
			return {
				jobs: object.derive([shown], ([data]) => data.jobs),
				bots: object.derive([shown], ([data]) => data.bots),
				free: object.derive([shown], ([data]) => data.free),
				cancel: ({ id }, ctx) => {
					// Like the bots plugin's cancel: checks `shown`, the async visibility state, not the store.
					const data = shown.value;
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

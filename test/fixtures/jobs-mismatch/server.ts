import { allow, constant, defineFacet, deny } from "@earendil-works/pi-roam/v1";
import { JobsPage } from "./contract.ts";

export default defineFacet((host) => {
	host.serve(
		JobsPage,
		(_params, _principal, _admitted, object) => {
			const held = object.writable({ jobs: [] as string[], bots: [] as string[] });
			return {
				jobs: object.derive([held], ([data]) => data.jobs),
				bots: object.derive([held], ([data]) => data.bots),
				cancel: () => null,
			};
		},
		{
			admit: (_params, principal) => constant(principal.kind === "person" ? allow({}) : deny("People only")),
		},
	);
});

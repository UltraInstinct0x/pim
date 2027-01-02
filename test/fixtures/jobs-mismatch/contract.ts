// A different `howaboua.bots` jobs contract with the same name and version but another shape, so its fingerprint does
// not match the copy Pim ships: Chord refuses the binding as `contract_mismatch`.

import { arr, method, nul, obj, plugin, Server, str } from "@earendil-works/pi-roam/v1";

export const testPlugin = plugin("test.jobs-mismatch");
const botsPlugin = plugin("howaboua.bots");

export const JobsPage = botsPlugin.remote("jobs", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	admission: obj({}),
	state: { jobs: arr(str()), bots: arr(str()) },
	methods: { cancel: method(obj({ id: str() }), nul()) },
});

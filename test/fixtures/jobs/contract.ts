// howaboua.bots' `JobsPage` (version 1) as the bots plugin serves it, with a local store the test fills and reads.
// Test-only: the names and schema match the bots plugin's contract, so Chord binds the remote object Pim's copy names.

import { arr, bool, int, method, nul, nullable, obj, oneOf, opt, plugin, Server, SessionId, str } from "@earendil-works/pi-roam/v1";

export const testPlugin = plugin("test.jobs");
const botsPlugin = plugin("howaboua.bots");

export const JobState = oneOf("working", "sleeping", "waiting", "done", "failed");

export const Job = obj({
	id: str(),
	bot: SessionId,
	title: str({ min: 1, max: 120 }),
	state: JobState,
	note: str({ max: 4_000 }),
	says: str({ max: 4_000 }),
	until: int(),
	from: nullable(SessionId),
	question: str(),
	request: str(),
	made: int(),
	at: int(),
	own: bool(),
	run: int(),
	idle: int(),
});

export const Bot = obj({ session: SessionId, name: str(), about: str() });

export const JobsPage = botsPlugin.remote("jobs", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	admission: obj({}),
	state: { jobs: arr(Job), bots: arr(Bot), free: arr(SessionId) },
	methods: { cancel: method(obj({ id: str() }), nul()) },
});

export const FixtureData = obj({ jobs: arr(Job), bots: arr(Bot), free: arr(SessionId), delay: opt(int({ min: 0 })) });

export const FixtureStore = testPlugin.local("store", {
	version: 1,
	params: {},
	members: {
		data: FixtureData,
		set: method(FixtureData, nul()),
	},
});

export const Fixture = testPlugin.remote("fixture", {
	version: 1,
	params: {},
	hostAddress: () => Server(),
	admission: obj({}),
	state: { data: FixtureData },
	methods: { set: method(FixtureData, nul()) },
});

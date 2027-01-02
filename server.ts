// The iOS app's HTTP routes (`/x/khosla.ios/...`). Every route needs a signed-in request (a bearer token from Pi's own
// device link) and does everything as that person, through the same objects their page holds: what they may not see or
// do is refused by Pi, never decided here.

import {
	arr,
	type Ctx,
	contribute,
	defineFacet,
	forbidden,
	invalid,
	isChordError,
	obj,
	type PiRoamPrincipal,
	str,
} from "@earendil-works/pi-roam/v1";
import { ModelChoice } from "@earendil-works/pi-roam/v1/harness";
import { checkValue, Http, type HttpRequest, type HttpResponse, ServerRuntime } from "@earendil-works/pi-roam/v1/server";
import { LocationChoiceInput } from "@earendil-works/pi-roam/v1/sessions";
import { SshAddress, SshHostKeys } from "@earendil-works/pi-roam/v1/ssh";
import { serveAlerts } from "./alerts.ts";
import { type Attached, attach } from "./attachments.ts";
import { agentsOf, answer, answerForm, archiveAgent, archiveAllAgents, decline, threadsOf, type Waiting, waiting, workOf } from "./board.ts";
import { cancelBotJob, jobIdOf, listBotJobs } from "./bots.ts";
import { chiefOf, letInto, serveChiefs, setChief } from "./chief.ts";
import { documents, readDocument, renameDocument, setStep } from "./documents.ts";
import { type Address, addServer, addVakna, machines, moveWork, placeOfWork, scan } from "./machines.ts";
import { archived, models, move, newModels, pin, rename, restore, setModel } from "./manage.ts";
import { parseFormAnswer } from "./forms.ts";
import { layout } from "./layout.ts";
import { servePhone } from "./phone.ts";
import { servePim } from "./pim.ts";
import { iosPlugin } from "./plugin.ts";
import { sessionThings } from "./things.ts";
import { archiveSession, home, makeSpace, markRead, readImage, readSession, readStep, type Seen, sendTo, startSession, stopSession } from "./sessions.ts";
import { SOURCE_IDS_MAX, sourceOfWidget, sourcesOf } from "./sources.ts";
import {
	widgetChange,
	widgetFrame,
	widgetHost,
	widgetSend,
	widgetState,
	widgetViewUrl,
	widgetsOf,
	WIDGET_HOST_PATH,
} from "./widgets.ts";

type Answer = Extract<HttpResponse, { readonly kind: "json" }>["value"];
type Handler = (request: HttpRequest, ctx: Ctx<PiRoamPrincipal>) => Promise<Answer>;

/** The spaces a chief works in. */
const Spaces = arr(str({ min: 1, max: 200 }), { max: 100 });

/** The files a message may come with. */
const FilesSent = arr(
	obj({ machine: str({ min: 1, max: 200 }), path: str({ min: 1, max: 4096 }), name: str({ min: 1, max: 200 }) }),
	{ max: 10 },
);

/** Longest message taken from the app: more than anyone types on a phone. */
const TEXT_MAX = 100_000;

export default defineFacet((host) => {
	serveChiefs(host);
	serveAlerts(host);
	servePim(host);
	servePhone(host);
	contribute(host, iosPlugin.id("routes"), (self) => {
		const runtime = self.registry(ServerRuntime);
		self.contribute(Http, {
			routes: {
				[`GET ${iosPlugin.route("ui")}`]: route(async () => layout),
				[`GET ${iosPlugin.route("home")}`]: route((_request, ctx) => board(ctx)),
				[`POST ${iosPlugin.route("spaces")}`]: route(async (request, ctx) => {
					const made = await makeSpace(text(await fields(request), "name", 60).trim(), runtime.value.home, ctx);
					// The chief works in every space made in the app, as in those it was let into.
					const { chief } = await board(ctx);
					if (chief !== null) await letInto(made.id, chief, ctx);
					return made;
				}),
				[`POST ${iosPlugin.route("spaces/:space/name")}`]: route(async (request, ctx) => {
					await rename(request.params.space!, text(await fields(request), "name", 200).trim(), ctx);
					return {};
				}),
				[`GET ${iosPlugin.route("archived")}`]: route((_request, ctx) => archived(ctx)),
				[`POST ${iosPlugin.route("sessions/:session/restore")}`]: route(async (request, ctx) => {
					await restore(request.params.session!, text(await fields(request), "parent", 200), ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/name")}`]: route(async (request, ctx) => {
					await rename(request.params.session!, text(await fields(request), "name", 200).trim(), ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/pin")}`]: route(async (request, ctx) => {
					const { pinned } = await fields(request);
					if (typeof pinned !== "boolean") throw invalid("args", "ios: `pinned` is needed");
					await pin(request.params.session!, pinned, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/move")}`]: route(async (request, ctx) => {
					const { place } = await fields(request);
					if (place !== undefined && typeof place !== "string") throw invalid("args", "ios: `place` is a space's id");
					await move(request.params.session!, place ?? "", ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("chief")}`]: route(async (request, ctx) => {
					const { spaces } = await fields(request);
					const problem = checkValue(Spaces, spaces);
					if (problem !== undefined) throw invalid("args", `ios: the spaces: ${problem}`);
					const { sessions } = await home(ctx);
					// Cast: checked against its schema right above.
					return setChief(spaces as string[], (session) => sessions.some(({ id }) => id === session), ctx);
				}),
				[`POST ${iosPlugin.route("questions/:question/answer")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					if (body.form !== undefined) await answerForm(request.params.question!, parseFormAnswer(body.form), ctx);
					else await answer(request.params.question!, text(body, "text", 4000), ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("questions/:question/decline")}`]: route(async (request, ctx) => {
					await decline(request.params.question!, ctx);
					return {};
				}),
				[`GET ${iosPlugin.route("sessions/:session/agents")}`]: route((request, ctx) =>
					agentsOf(request.params.session!, ctx),
				),
				[`GET ${iosPlugin.route("sessions/:session/threads")}`]: route((request, ctx) =>
					threadsOf(request.params.session!, ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/agents/archive-all")}`]: route((request, ctx) =>
					archiveAllAgents(request.params.session!, ctx),
				),
				[`GET ${iosPlugin.route("bots/jobs")}`]: route((_request, ctx) => listBotJobs(ctx)),
				[`POST ${iosPlugin.route("bots/jobs/:job/cancel")}`]: route(async (request, ctx) => {
					await cancelBotJob(jobIdOf(request.params.job ?? ""), ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/agents/:conversation/archive")}`]: route(async (request, ctx) => {
					const { archived } = await fields(request);
					if (typeof archived !== "boolean") throw invalid("args", "ios: `archived` is needed");
					await archiveAgent(request.params.session!, request.params.conversation!, archived, ctx);
					return {};
				}),
				[`GET ${iosPlugin.route("machines")}`]: route((request, ctx) => machines(request.query.get("place") ?? "", ctx)),
				[`POST ${iosPlugin.route("machines/scan")}`]: route(async (request, ctx) => scan(addressOf(await fields(request)), ctx)),
				[`POST ${iosPlugin.route("machines")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					const name = text(body, "name", 200).trim();
					if (body.box !== undefined) return addVakna(name, text(body, "box", 128).trim(), ctx);
					const problem = checkValue(SshHostKeys, body.keys);
					if (problem !== undefined) throw invalid("args", `ios: the keys: ${problem}`);
					// Cast: checked against its schema right above.
					return addServer(name, addressOf(body), body.keys as string[], ctx);
				}),
				[`GET ${iosPlugin.route("sessions/:session/location")}`]: route((request, ctx) =>
					placeOfWork(request.params.session!, ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/location")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					await moveWork(request.params.session!, text(body, "machine", 200), text(body, "folder", 4096), ctx);
					return {};
				}),
				[`GET ${iosPlugin.route("widgets/sources")}`]: route((request, ctx) =>
					sourcesOf({ session: sessionQuery(request), ids: sourceIds(request) }, ctx),
				),
				[`GET ${iosPlugin.route("sessions/:session/widgets")}`]: route((request, ctx) => widgetsOf(request.params.session!, ctx)),
				[`GET ${iosPlugin.route("sessions/:session/widgets/:widget/source")}`]: route(async (request, ctx) => ({
					source: await sourceOfWidget(request.params.session!, request.params.widget!, ctx),
				})),
				[`GET ${iosPlugin.route("sessions/:session/widgets/:widget/frame")}`]: route((request, ctx) =>
					widgetFrame(request.params.session!, request.params.widget!, versionOf(request.query.get("version")), ctx),
				),
				[`GET ${iosPlugin.route("sessions/:session/widgets/:widget/view-url")}`]: route((request, ctx) =>
					widgetViewUrl(request.params.session!, request.params.widget!, versionOf(request.query.get("version")), ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/widgets/:widget/send")}`]: route(async (request, ctx) =>
					widgetSend(request.params.session!, request.params.widget!, await fields(request), ctx),
				),
				[`GET ${iosPlugin.route("sessions/:session/widgets/:widget/state")}`]: route((request, ctx) =>
					widgetState(request.params.session!, request.params.widget!, ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/widgets/:widget/state")}`]: route(async (request, ctx) =>
					widgetChange(request.params.session!, request.params.widget!, await fields(request), ctx),
				),
				// The host page a widget's frame is shown in (a signed, one-time URL; the frame's bridge talks to the app).
				[`GET ${WIDGET_HOST_PATH}/:session/:widget/:version`]: {
					page: true,
					handler: (request, ctx) => widgetHost(request, ctx as Ctx<PiRoamPrincipal>),
				},
				[`GET ${iosPlugin.route("sessions/:session/steps/:entry")}`]: route((request, ctx) => {
					const entry = Number(request.params.entry);
					if (!Number.isSafeInteger(entry) || entry < 1) throw invalid("args", "ios: no such step");
					const agent = request.query.get("agent") ?? undefined;
					return readStep(request.params.session!, agent, entry, request.query.get("call") ?? "", ctx);
				}),
				[`GET ${iosPlugin.route("sessions/:session/images/:entry/:image")}`]: mediaRoute(async (request, ctx) => {
					const entry = Number(request.params.entry);
					if (!Number.isSafeInteger(entry) || entry < 1) throw invalid("args", "ios: no such image");
					const image = request.params.image ?? "";
					if (!/^[A-Za-z0-9_-]{1,80}$/.test(image)) throw invalid("args", "ios: no such image");
					const agent = request.query.get("agent") ?? undefined;
					const { mime, bytes } = await readImage(request.params.session!, agent, entry, image, ctx);
					return {
						kind: "bytes",
						mime,
						size: bytes.byteLength,
						inline: true,
						read: async (offset, length) => bytes.slice(offset, offset + length),
						headers: { "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff" },
					};
				}),
				[`GET ${iosPlugin.route("models")}`]: route((request, ctx) =>
					newModels(request.query.get("place") ?? "", runtime.value, ctx),
				),
				[`GET ${iosPlugin.route("sessions/:session/models")}`]: route((request, ctx) =>
					models(request.params.session!, runtime.value, ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/model")}`]: route(async (request, ctx) => {
					await setModel(request.params.session!, modelOf(await fields(request)), ctx);
					return {};
				}),
				[`GET ${iosPlugin.route("sessions/:session/things")}`]: route((request, ctx) => sessionThings(request.params.session!, ctx)),
				[`GET ${iosPlugin.route("documents")}`]: route((_request, ctx) => documents(ctx)),
				[`GET ${iosPlugin.route("documents/:workspace/:document")}`]: route((request, ctx) =>
					readDocument(request.params.workspace!, request.params.document!, ctx),
				),
				[`POST ${iosPlugin.route("documents/:workspace/:document/name")}`]: route(async (request, ctx) => {
					await renameDocument(request.params.workspace!, request.params.document!, text(await fields(request), "name", 200).trim(), ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("documents/:workspace/:document/step")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					const { line, done } = body;
					if (typeof line !== "number" || typeof done !== "boolean") throw invalid("args", "ios: `line` and `done` are needed");
					const step = { line, done, text: text(body, "text", TEXT_MAX) };
					await setStep(request.params.workspace!, request.params.document!, step, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					const place = body.place === undefined ? "" : text(body, "place", 200);
					const model = body.model === undefined ? {} : { model: modelOf(body.model) };
					const first = body.text === undefined ? {} : { text: text(body, "text", TEXT_MAX) };
					const name = body.name === undefined ? {} : { name: text(body, "name", 200).trim() };
					const said = { ...first, ...name, requestId: text(body, "requestId", 100) };
					const at = body.location === undefined ? {} : { location: locationOf(body.location) };
					const profile = body.profile === undefined ? {} : { profile: text(body, "profile", 64).trim() };
					return startSession({ place, ...said, ...model, ...at, ...profile, runtime: runtime.value }, ctx);
				}),
				[`GET ${iosPlugin.route("sessions/:session")}`]: route((request, ctx) =>
					readSession(request.params.session!, request.query.get("agent") ?? undefined, seenOf(request), ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/messages")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					const files = filesOf(body.files);
					// Files alone are a message too.
					const said = files.length > 0 && body.text === "" ? "" : text(body, "text", TEXT_MAX);
					const message = {
						text: said,
						files,
						requestId: text(body, "requestId", 100),
						...agentOf(body),
						after: body.after === true,
					};
					await sendTo(request.params.session!, message, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/files")}`]: route(async (request, ctx) =>
					attach(request.params.session!, text(await fields(request), "name", 200), ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/stop")}`]: route(async (request, ctx) => {
					const session = request.params.session!;
					const working = async () => {
						const { agents } = await agentsOf(session, ctx);
						return agents.filter(({ state }) => state === "working").map(({ id }) => id);
					};
					await stopSession(session, agentOf(await fields(request)).agent, working, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/archive")}`]: route(async (request, ctx) => {
					await archiveSession(request.params.session!, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/read")}`]: route(async (request, ctx) => {
					const { at } = await fields(request);
					if (typeof at !== "number" || !Number.isSafeInteger(at) || at < 0) throw invalid("args", "ios: `at` is a time");
					// A client may not mark the future read: no later answer would count as new.
					await markRead(request.params.session!, Math.min(at, Date.now()), ctx);
					return {};
				}),
			},
		});
	});
});

/** Home: the spaces and sessions, what the working ones do, what waits for the person, and their chief. */
async function board(ctx: Ctx<PiRoamPrincipal>) {
	const [{ places, sessions }, questions, made] = await Promise.all([home(ctx), waiting(ctx), chiefOf(ctx)]);
	const works = await Promise.all(sessions.map(({ id, state }) => (state === "working" ? workOf(id, ctx) : null)));
	const asking = new Set(questions.map(({ session }: Waiting) => session));
	return {
		places,
		sessions: sessions.map((session, index) => ({
			...session,
			state: asking.has(session.id) ? ("needs-you" as const) : session.state,
			work: works[index] ?? null,
		})),
		questions,
		chief: sessions.some(({ id }) => id === made) ? made : null,
	};
}

/** The subagent a body names, if any. */
function agentOf(body: Readonly<Record<string, unknown>>): { agent?: string } {
	return body.agent === undefined ? {} : { agent: text(body, "agent", 100) };
}

/** A route for a signed-in person answering bytes (an image); Pi's refusals become a bare status. */
function mediaRoute(
	handler: (request: HttpRequest, ctx: Ctx<PiRoamPrincipal>) => Promise<HttpResponse>,
): (request: HttpRequest, ctx: Ctx) => Promise<HttpResponse> {
	return async (request, context) => {
		const ctx = context as Ctx<PiRoamPrincipal>;
		try {
			if (ctx.principal?.kind !== "person") throw forbidden("ios: a person only");
			return await handler(request, ctx);
		} catch (error) {
			if (!isChordError(error)) throw error;
			const status = error.code === "forbidden" ? 403 : error.code === "invalid" ? 400 : undefined;
			if (status === undefined) throw error;
			return { kind: "error", status };
		}
	};
}

/** A route for a signed-in person answering JSON; Pi's refusals become a status and `{ error }` the app can show. */
function route(handler: Handler): (request: HttpRequest, ctx: Ctx) => Promise<HttpResponse> {
	return async (request, context) => {
		// Cast: Chord types a route's principal as any app's; the server authenticated a Pi Roam one.
		const ctx = context as Ctx<PiRoamPrincipal>;
		try {
			if (ctx.principal?.kind !== "person") throw forbidden("ios: a person only");
			return { kind: "json", value: await handler(request, ctx), headers: { "Cache-Control": "no-store" } };
		} catch (error) {
			if (!isChordError(error)) throw error;
			const status = error.code === "forbidden" ? 403 : error.code === "invalid" ? 400 : undefined;
			if (status === undefined) throw error;
			return { kind: "json", status, value: { error: error.message } };
		}
	};
}

/** A widget source query's `session` (`?session=…`): only that session, checked as a bounded id. */
function sessionQuery({ query }: HttpRequest): string | undefined {
	const raw = query.get("session");
	if (raw === null) return undefined;
	if (raw.length === 0 || raw.length > 200) throw invalid("args", "ios: `session` is a session id");
	return raw;
}

/** A widget source query's `ids` (`?ids=a,b,c`, at most 30 widget ids): only those widgets. */
function sourceIds({ query }: HttpRequest): string[] | undefined {
	const raw = query.get("ids");
	if (raw === null) return undefined;
	if (raw === "") return [];
	const ids = raw.split(",").map((id) => id.trim());
	if (ids.length === 0 || ids.length > SOURCE_IDS_MAX) {
		throw invalid("args", `ios: \`ids\` takes at most ${SOURCE_IDS_MAX} widget ids`);
	}
	const unique = new Set<string>();
	for (const id of ids) {
		if (!/^[A-Za-z0-9_-]{1,200}$/.test(id)) throw invalid("args", "ios: `ids` takes widget ids");
		unique.add(id);
	}
	return [...unique];
}

/** The versions the app has already (`?items=…&live=…`), if it names any. */
function seenOf({ query }: HttpRequest): Seen | undefined {
	const items = query.get("items");
	const live = query.get("live");
	return items === null || live === null ? undefined : { items, live };
}

/** A widget version from the query (`?version=3`), if it names one: a version is 1 or more. */
function versionOf(value: string | null): number | undefined {
	if (value === null) return undefined;
	const version = Number(value);
	if (!Number.isSafeInteger(version) || version < 1) throw invalid("args", "ios: `version` is a widget version");
	return version;
}

/** The request's body as an object. */
async function fields(request: HttpRequest): Promise<Readonly<Record<string, unknown>>> {
	let body: unknown;
	try {
		body = await request.json();
	} catch {
		throw invalid("args", "ios: a JSON object is needed");
	}
	if (typeof body !== "object" || body === null || Array.isArray(body)) throw invalid("args", "ios: an object is needed");
	return body as Readonly<Record<string, unknown>>;
}

/** `body`'s SSH address, checked as Pi checks it. */
function addressOf({ host, user, port }: Readonly<Record<string, unknown>>): Address {
	const address = { host, ...(user === undefined || user === "" ? {} : { user }), ...(port === undefined ? {} : { port }) };
	const problem = checkValue(SshAddress, address);
	if (problem !== undefined) throw invalid("args", "That isn’t an address SSH can use.");
	// Cast: checked against its schema right above.
	return address as Address;
}

/** `value` as where a session works, checked. */
function locationOf(value: unknown): LocationChoiceInput {
	const problem = checkValue(LocationChoiceInput, value);
	if (problem !== undefined) throw invalid("args", `ios: the location: ${problem}`);
	// Cast: checked against its schema right above.
	return value as LocationChoiceInput;
}

/** `value` as a message's files, checked: what `files` answered for each. */
function filesOf(value: unknown): Attached[] {
	if (value === undefined) return [];
	const problem = checkValue(FilesSent, value);
	if (problem !== undefined) throw invalid("args", `ios: the files: ${problem}`);
	// Cast: checked against its schema right above. Whether the agent may read each is Pi's to say.
	return value as Attached[];
}

/** `value` as a model choice, checked. */
function modelOf(value: unknown): ModelChoice {
	const problem = checkValue(ModelChoice, value);
	if (problem !== undefined) throw invalid("args", `ios: the model: ${problem}`);
	// Cast: checked against its schema right above.
	return value as ModelChoice;
}

/** Field `name` of `body`: a text of 1 to `max` characters that is not blank. */
function text(body: Readonly<Record<string, unknown>>, name: string, max: number): string {
	const value = body[name];
	if (typeof value !== "string" || value.trim() === "" || value.length > max)
		throw invalid("args", `ios: \`${name}\` is a text of 1 to ${max} characters`);
	return value;
}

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
import { type Attached, attach } from "./attachments.ts";
import { documents, readDocument, setStep } from "./documents.ts";
import { archived, models, move, newModels, pin, rename, restore, setModel } from "./manage.ts";
import { iosPlugin } from "./plugin.ts";
import { archiveSession, home, makeSpace, markRead, readSession, type Seen, sendTo, startSession, stopSession } from "./sessions.ts";

type Answer = Extract<HttpResponse, { readonly kind: "json" }>["value"];
type Handler = (request: HttpRequest, ctx: Ctx<PiRoamPrincipal>) => Promise<Answer>;

/** The files a message may come with. */
const FilesSent = arr(
	obj({ machine: str({ min: 1, max: 200 }), path: str({ min: 1, max: 4096 }), name: str({ min: 1, max: 200 }) }),
	{ max: 10 },
);

/** Longest message taken from the app: more than anyone types on a phone. */
const TEXT_MAX = 100_000;

export default defineFacet((host) => {
	contribute(host, iosPlugin.id("routes"), (self) => {
		const runtime = self.registry(ServerRuntime);
		self.contribute(Http, {
			routes: {
				[`GET ${iosPlugin.route("home")}`]: route((_request, ctx) => home(ctx)),
				[`POST ${iosPlugin.route("spaces")}`]: route(async (request, ctx) =>
					makeSpace(text(await fields(request), "name", 60).trim(), runtime.value.home, ctx),
				),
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
				[`GET ${iosPlugin.route("documents")}`]: route((_request, ctx) => documents(ctx)),
				[`GET ${iosPlugin.route("documents/:workspace/:document")}`]: route((request, ctx) =>
					readDocument(request.params.workspace!, request.params.document!, ctx),
				),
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
					return startSession({ place, ...said, ...model }, ctx);
				}),
				[`GET ${iosPlugin.route("sessions/:session")}`]: route((request, ctx) =>
					readSession(request.params.session!, seenOf(request), ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/messages")}`]: route(async (request, ctx) => {
					const body = await fields(request);
					const files = filesOf(body.files);
					// Files alone are a message too.
					const said = files.length > 0 && body.text === "" ? "" : text(body, "text", TEXT_MAX);
					const message = { text: said, files, requestId: text(body, "requestId", 100) };
					await sendTo(request.params.session!, message, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/files")}`]: route(async (request, ctx) =>
					attach(request.params.session!, text(await fields(request), "name", 200), ctx),
				),
				[`POST ${iosPlugin.route("sessions/:session/stop")}`]: route(async (request, ctx) => {
					await stopSession(request.params.session!, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/archive")}`]: route(async (request, ctx) => {
					await archiveSession(request.params.session!, ctx);
					return {};
				}),
				[`POST ${iosPlugin.route("sessions/:session/read")}`]: route(async (request, ctx) => {
					const { at } = await fields(request);
					if (typeof at !== "number" || !Number.isSafeInteger(at) || at < 0) throw invalid("args", "ios: `at` is a time");
					await markRead(request.params.session!, at, ctx);
					return {};
				}),
			},
		});
	});
});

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

/** The versions the app has already (`?items=…&live=…`), if it names any. */
function seenOf({ query }: HttpRequest): Seen | undefined {
	const items = query.get("items");
	const live = query.get("live");
	return items === null || live === null ? undefined : { items, live };
}

/** The request's body as an object. */
async function fields(request: HttpRequest): Promise<Readonly<Record<string, unknown>>> {
	const body = await request.json();
	if (typeof body !== "object" || body === null || Array.isArray(body)) throw invalid("args", "ios: an object is needed");
	return body;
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

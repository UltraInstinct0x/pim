// A throwaway Pi with invented projects for the pictures of the README, behind a proxy that gives the scripted models
// readable names. It writes a one-time sign-in link to the file named by its argument.
import { cp, mkdtemp, readdir, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createServer, request } from "node:http";
import { fileURLToPath } from "node:url";
import { BACKGROUND_CONTEXT as context, until, Workspace, type WorkspaceId, withTicks } from "@earendil-works/pi-roam/v1";
import { Project } from "@earendil-works/pi-roam/v1/coding";
import { makeWorkspace, OneThing, Things } from "@earendil-works/pi-roam/v1/server";
import { DocumentKind } from "@earendil-works/pi-roam/v1/markdown-documents";
import { SessionDefaultsKind } from "@earendil-works/pi-roam/v1/sessions";
import { MySignIns } from "@earendil-works/pi-roam/v1/sign-in";
import { callAnswer, ids, owner as machineOwner, TEST_MODEL_PROVIDER, testModelProvider, testServer, within } from "@earendil-works/pi-roam/v1/testing";
const src = fileURLToPath(new URL("../", import.meta.url));
const linkFile = process.argv[2] ?? "link.txt";
const plugin = await mkdtemp(join(tmpdir(), "ios-demo-"));
for (const n of await readdir(src)) if (/\.(tsx?|json|png)$/.test(n) || n === "web") await cp(join(src, n), join(plugin, n), { recursive: true });
// What the working session runs: it goes on for as long as pictures are taken.
await writeFile(join(plugin, "resize-photos"), "#!/bin/sh\nexec sleep 3000\n", { mode: 0o755 });
const t = await testServer({ plugins: [plugin, TEST_MODEL_PROVIDER] }, context);
const owner = await machineOwner(t, context);
const client = await t.client(owner, context);
const pi = await t.host.root(async (ctx) => (await ctx.get(Things, {})).pi({}, ctx), context);
const model = async (answers: readonly string[]) => ({
	provider: await testModelProvider(t, { workspace: pi, by: owner, script: answers }, context),
	model: ids.model("faux-1"),
	thinking: "off" as const,
});
/** Sessions made from now on run on a model answering `answers`, one per request, the last again and again. */
async function script(answers: readonly string[]) {
	const provider = await testModelProvider(t, { workspace: pi, by: owner, script: answers }, context);
	const one = await t.host.get(OneThing, { kind: SessionDefaultsKind.name }, context);
	const defaults = await until(one.thing, (id) => id !== "", within("defaults", context));
	await client.root(async (ctx) => {
		const ref = await ctx.get(SessionDefaultsKind.contract, { workspace: pi, thing: ids.thing(defaults, SessionDefaultsKind) });
		await withTicks(ref, "edit")!.setFields({ model: { provider, model: ids.model("faux-1"), thinking: "off" } }, ctx);
	}, context);
}
const token = t.token(owner);
const post = async (path: string, body: unknown) => {
	const answer = await fetch(`http://127.0.0.1:${t.port}/x/khosla.ios/${path}`, {
		method: "POST",
		headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
		body: JSON.stringify(body),
	});
	if (!answer.ok) console.log(path, answer.status, await answer.text());
	return answer.json();
};
const step = (command: string) => callAnswer("bash", { command });
// The chief, made last, runs on what sessions start with by default.
await script([
	step("true"),
	"Three things are moving.\n\n- **Lisbon trip:** flights compared. Your stay is waiting for a yes.\n- **Bakery site:** three agents are speeding up the photo pages.\n- **Garden:** beds measured, timber is next.\n\nOnly the stay needs you today.",
]);
const project = (name: string) =>
	t.host.root(async (ctx) => {
		const by = { kind: "person", person: owner.person } as const;
		const input = { folder: ids.folder(plugin) };
		return (await makeWorkspace(await ctx.get(Things, {}), Project, { workspace: pi, name, input, by }, ctx)).workspace;
	}, context);
const bakery = await project("Bakery site");
const lisbon = await project("Lisbon trip");
const garden = await project("Garden");
const club = await project("Book club");
let n = 0;
const ask = async (place: string | undefined, text: string, answers: string[]): Promise<string> => {
	const where = place === undefined ? {} : { place };
	return (await post("sessions", { ...where, text, model: await model(answers), requestId: `s${n++}` })).id;
};
await ask(undefined, "Gift ideas for a gardener", ["Good secateurs, a soil knife, or a year of seeds by post."]);
await ask(garden, "What to sow in March", ["Broad beans, peas and spinach outside; tomatoes on the windowsill."]);
const beds = await ask(garden, "Plan the raised beds", [step("true"), "The plan is ready: three beds along the south wall."]);
await ask(club, "Rules for choosing books", ["Short, in print, and nobody has read it yet."]);
const book = await ask(club, "Pick a book for March", [step("true"), "Three short novels fit. I'd take the funny one."]);
const hours = await ask(bakery, "Update the opening hours", ["Done. Sundays now say 8 to 13, on the page and in the footer."]);
await ask(lisbon, "Compare the flights", ["Thursday evening out and Monday noon back is cheapest, and direct both ways."]);
await new Promise((resolve) => setTimeout(resolve, 3500));
const stay =
	'return await tools.pi__things__workspace__ask({ question: "Which place should I hold for four nights?", ' +
	'choices: ["Flat in Alfama, 118 € a night", "Hotel in Baixa, 142 € a night"], ' +
	'why: "Both can be cancelled until Friday. I would take the flat: it is quieter." });';
await ask(lisbon, "Find a place to stay", [callAnswer("codemode", { code: stay }), "I asked you which to hold.", "Held the flat."]);
const spawn =
	'for (const name of ["Image sizes", "Caching", "Phone layout"]) ' +
	"await tools.pi__subagents__tools__spawn({ name, task: name });";
await ask(bakery, "Speed up the photo pages", [callAnswer("codemode", { code: spawn }), step("./resize-photos --width 1600")]);
for (const session of [hours, book]) await post(`sessions/${session}/read`, { at: 1 });
const goal =
	"Three beds along the south wall, planted by **April**.\n\n## Steps\n\n- [x] Measure the wall\n- [x] Draw the plan\n" +
	"- [ ] Order the timber\n  - [ ] Pick larch or oak\n- [ ] Fill with compost\n- [ ] Plant the beans\n\n## Cost\n\n" +
	"| Item | Amount | Price |\n| --- | --- | --- |\n| Larch boards | 12 | 180 € |\n| Compost | 1.5 m³ | 95 € |\n";
await client.root(async (ctx) => {
	const make = withTicks(await ctx.get(Workspace, { workspace: beds as WorkspaceId }), "make")!;
	await make.makeThing({ kind: DocumentKind.name, name: "Raised beds", input: { markdown: goal } }, ctx);
}, context);
await post("chief", { spaces: [bakery, lisbon, garden, club] });

const named = (text: string) =>
	text
		.replaceAll('"name":"faux-1"', '"name":"Everyday"')
		.replaceAll('"name":"faux-thinking"', '"name":"Deep thinker"')
		.replaceAll('"name":"Faux"', '"name":"Models"');
const proxy = createServer((req, res) => {
	const headers = { ...req.headers, host: `127.0.0.1:${t.port}` };
	const up = request({ host: "127.0.0.1", port: t.port, path: req.url, method: req.method, headers }, (from) => {
		const parts: Buffer[] = [];
		from.on("data", (part) => parts.push(part));
		from.on("end", () => {
			const { "content-length": _length, "transfer-encoding": _encoding, ...rest } = from.headers;
			const whole = Buffer.concat(parts);
			const body = String(rest["content-type"]).includes("json") ? Buffer.from(named(whole.toString())) : whole;
			res.writeHead(from.statusCode ?? 502, { ...rest, "content-length": body.length }).end(body);
		});
	});
	up.on("error", () => res.destroy());
	req.pipe(up);
});
await new Promise<void>((resolve) => proxy.listen(0, "127.0.0.1", resolve));
const { port } = proxy.address() as { port: number };
const origin = `http://127.0.0.1:${t.port}`;
const { url } = await client.root(async (ctx) => (await ctx.get(MySignIns, {})).linkDevice({ origin }, ctx), context);
// The page talks over a socket, which the proxy doesn't: `make-web.sh` names the models in its own copy instead.
await writeFile(linkFile, process.env.PIM_WEB === undefined ? url.replace(`:${t.port}/`, `:${port}/`) : url);
process.on("SIGTERM", async () => {
	await t.close(context);
	process.exit(0);
});

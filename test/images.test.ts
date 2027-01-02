// Images in the transcript: entry image parts (validated against their exact entry, never hidden mention expansions),
// ordinary tool images in a step's detail, generated files featured on the steps item from a settled generate_images
// call's own data, and malformed stored records dropped one by one.

import assert from "node:assert/strict";
import { it } from "node:test";
import type { EntryRecord } from "@earendil-works/pi-roam/v1/web";
import {
	CODEMODE_TOOL,
	GENERATE_TOOL,
	displayableEntryImages,
	generatedSavedCandidates,
	ordinaryResultImages,
	scopedUploadPath,
	visibleImagesOfEntry,
} from "../images.ts";
import { detailOf } from "../steps.ts";
import { itemsOf } from "../transcript.ts";

const SESSION = "s1";
const MACHINE = "m1";

function ref(entry: number, part: number, message = 0) {
	return { kind: "entry", entry, message, part };
}

function picture(entry: number, part: number, message = 0, mimeType = "image/png", width = 2, height = 3): unknown {
	return { type: "image", mimeType, width, height, ref: ref(entry, part, message) };
}

function record(id: number, kind: string, model: unknown, data?: unknown): EntryRecord {
	return { id, conversationId: 1, kind, ...(data === undefined ? {} : { data }), model } as unknown as EntryRecord;
}

function input(id: number, content: unknown[], mentionBlocks = 0, kind = "pi.harness.input"): EntryRecord {
	const author = { kind: "person", person: "p1", name: "Goku" };
	const data =
		kind === "pi.harness.input"
			? {
					author,
					...(mentionBlocks === 0
						? {}
						: {
								mentions: [
									{
										type: "pi.files.file",
										subject: { machine: MACHINE, path: "/tmp/uploads/s1/one.png" },
										label: "one.png",
										at: 0,
										end: 1,
										outcome: "expanded",
										blocks: mentionBlocks,
									},
								],
							}),
				}
			: { harness: "drawn", author, drawn: {} };
	return record(id, kind, [{ role: "user", content, timestamp: 1 }], data);
}

function call(id: number, callId: string, tool: string, args: unknown): EntryRecord {
	return record(id, "pi.assistant", [
		{ role: "assistant", content: [{ type: "toolCall", id: callId, name: tool, arguments: args }], timestamp: 2 },
	]);
}

function result(id: number, toolCallId: string, toolName: string, content: unknown[], details?: unknown): EntryRecord {
	return record(id, "pi.tool-result", [
		{ role: "toolResult", toolCallId, toolName, content, ...(details === undefined ? {} : { details }), timestamp: 3 },
	], { diagnostics: [] });
}

it("shows an input's visible image parts and never its hidden mention expansions", () => {
	const entry = input(
		10,
		[
			{ type: "text", text: "who:" },
			{ type: "text", text: "Look at this" },
			picture(10, 2),
			picture(10, 3, 0, "image/png"), // the mention's expanded image: hidden
		],
		1,
	);
	const images = visibleImagesOfEntry(entry, 0, (entry.model?.[0] as { content: unknown }).content);
	assert.deepEqual(images, [
		{ id: "e-10-0-2", mime: "image/png", width: 2, height: 3, source: { kind: "entry", entry: 10, message: 0, part: 2 } },
	]);
	assert.deepEqual(
		displayableEntryImages(entry).map((image) => image.id),
		["e-10-0-2"],
	);
	const [item] = itemsOf([entry], "p1");
	assert.equal(item?.kind, "input");
	if (item?.kind !== "input") return;
	assert.equal(item.text, "Look at this");
	assert.deepEqual(item.images?.map((image) => image.id), ["e-10-0-2"]);
	// The hidden expansion's image is not askable by index either: its id is not a displayable part of that entry.
	assert.equal(displayableEntryImages(entry).some((image) => image.id === "e-10-0-3"), false);
});

it("keeps an image-only input or answer, and drops malformed image parts individually", () => {
	const only = input(11, [{ type: "text", text: "who:" }, picture(11, 1)], 0);
	const items = itemsOf([only]);
	assert.equal(items.length, 1);
	assert.equal(items[0]?.kind, "input");
	if (items[0]?.kind === "input") assert.equal(items[0].text, "");
	if (items[0]?.kind === "input") assert.deepEqual(items[0].images?.map((image) => image.id), ["e-11-0-1"]);

	const broken = input(
		12,
		[
			{ type: "text", text: "who:" },
			{ type: "text", text: "Hi" },
			{ type: "image", mimeType: "image/svg+xml", ref: ref(12, 2) },
			{ type: "image", mimeType: "image/png", ref: ref(12, 99) },
			{ type: "image", mimeType: "image/png", ref: ref(99, 4) },
			picture(12, 5, 0, "image/jpeg", 10, 20),
		],
		0,
	);
	const [kept] = itemsOf([broken]);
	assert.equal(kept?.kind, "input");
	if (kept?.kind === "input") {
		assert.deepEqual(kept.images, [
			{ id: "e-12-0-5", mime: "image/jpeg", width: 10, height: 20, source: { kind: "entry", entry: 12, message: 0, part: 5 } },
		]);
	}

	const answer = record(
		13,
		"pi.assistant",
		[
			{
				role: "assistant",
				content: [{ type: "text", text: "Here it is" }, picture(13, 1, 0, "image/jpeg", 4, 3)],
				timestamp: 5,
			},
		],
	);
	const [answered] = itemsOf([answer]);
	assert.deepEqual(answered, {
		kind: "answer",
		id: "13",
		text: "Here it is",
		at: 5,
		images: [{ id: "e-13-0-1", mime: "image/jpeg", width: 4, height: 3, source: { kind: "entry", entry: 13, message: 0, part: 1 } }],
	});
	const imageOnly = record(14, "pi.assistant", [
		{ role: "assistant", content: [picture(14, 0)], timestamp: 6 },
	]);
	const [onlyAnswer] = itemsOf([imageOnly]);
	assert.equal(onlyAnswer?.kind, "answer");
	if (onlyAnswer?.kind === "answer") {
		assert.equal(onlyAnswer.text, "");
		assert.equal(onlyAnswer.images?.length, 1);
	}
});

it("features a saved-file-only generate_images call (Grok's JPEG) without opening its step", () => {
	const path = "/home/ubuntu/.local/share/pi/uploads/s1/c0eb9827-grok-test.jpg";
	const script = call(20, "call_codemode", CODEMODE_TOOL, { code: "..." });
	const settled = result(21, "call_codemode", CODEMODE_TOOL, [{ type: "text", text: "Script completed" }], {
		calls: [
			{ id: 1, name: "bash", args: "{}", status: "ok" },
			{
				id: 2,
				name: GENERATE_TOOL,
				args: "{}",
				status: "ok",
				subject: { images: [{ path, mimeType: "image/jpeg" }] },
			},
			{
				id: 3,
				name: GENERATE_TOOL,
				args: "{}",
				status: "error",
				subject: { images: [{ path: "/home/ubuntu/.local/share/pi/uploads/s1/failed.jpg", mimeType: "image/jpeg" }] },
			},
		],
	});
	const items = itemsOf([script, settled], undefined, { session: SESSION, machine: MACHINE });
	const steps = items.find((item) => item.kind === "steps");
	assert.ok(steps?.kind === "steps");
	if (steps?.kind !== "steps") return;
	assert.deepEqual(steps.featuredImages, [
		{
			id: steps.featuredImages?.[0]?.id,
			mime: "image/jpeg",
			name: "c0eb9827-grok-test.jpg",
			source: { kind: "file", machine: MACHINE, path },
		},
	]);
	assert.match(steps.featuredImages?.[0]?.id ?? "", /^f-[A-Za-z0-9_-]{22}$/);
	// The visible step list still has no picture count: the gallery is below its summary.
	assert.equal(steps.steps[0]?.imageCount, undefined);
	// Without a machine the file can't be addressed: nothing is shown, and nothing throws.
	const unmachined = itemsOf([script, settled], undefined, { session: SESSION });
	const bare = unmachined.find((item) => item.kind === "steps");
	assert.ok(bare?.kind === "steps" && bare.featuredImages === undefined);
});

it("scopes generated paths to the session's uploads folder and drops malformed records", () => {
	assert.equal(scopedUploadPath("/home/ubuntu/.local/share/pi/uploads/s1/a.jpg", "s1"), true);
	assert.equal(scopedUploadPath("/home/ubuntu/.local/share/pi/uploads/s2/a.jpg", "s1"), false);
	assert.equal(scopedUploadPath("/home/ubuntu/.local/share/pi/uploads/s1/../s1/a.jpg", "s1"), false);
	assert.equal(scopedUploadPath("/home/ubuntu/.local/share/pi/uploads/s1/nested/a.jpg", "s1"), false);
	assert.equal(scopedUploadPath("/home/ubuntu/Developer/pima/a.jpg", "s1"), false);
	assert.equal(scopedUploadPath("/etc/passwd", "s1"), false);

	const settled = result(31, "call_a", CODEMODE_TOOL, [{ type: "text", text: "ok" }], {
		calls: [
			{
				id: 1,
				name: GENERATE_TOOL,
				status: "ok",
				subject: {
					images: [
						null,
						{ path: 7 },
						{ path: "/etc/x.png", mimeType: "image/png" },
						{ path: "/home/ubuntu/.local/share/pi/uploads/s2/x.png", mimeType: "image/png" },
						{ path: "/home/ubuntu/.local/share/pi/uploads/s1/bad.svg", mimeType: "image/svg+xml" },
						{ path: "/home/ubuntu/.local/share/pi/uploads/s1/legacy.png" },
						{ path: "/home/ubuntu/.local/share/pi/uploads/s1/also.jpg", mimeType: "image/jpeg" },
						{ path: "/home/ubuntu/.local/share/pi/uploads/s1/also.jpg", mimeType: "image/jpeg" },
					],
				},
			},
		],
	});
	assert.equal(generatedSavedCandidates(settled, CODEMODE_TOOL).length, 6);
	const generated = itemsOf([call(30, "call_a", CODEMODE_TOOL, { code: "..." }), settled], undefined, {
		session: SESSION,
		machine: MACHINE,
	}).find((item) => item.kind === "steps");
	assert.ok(generated?.kind === "steps");
	if (generated?.kind !== "steps") return;
	assert.deepEqual(
		generated.featuredImages?.map((image) => [image.name, image.mime, image.source]),
		[
			["legacy.png", "image/png", { kind: "file", machine: MACHINE, path: "/home/ubuntu/.local/share/pi/uploads/s1/legacy.png" }],
			["also.jpg", "image/jpeg", { kind: "file", machine: MACHINE, path: "/home/ubuntu/.local/share/pi/uploads/s1/also.jpg" }],
		],
	);
	// Nothing malformed reached the item: no throw, no null images.
	assert.equal(generated.featuredImages?.every((image) => image.id.length > 0 && image.mime.startsWith("image/")), true);
});

it("features a direct generate_images result's saved answer or its own image blocks", () => {
	const path = "/tmp/uploads/s1/direct.webp";
	const saved = result(41, "call_g", GENERATE_TOOL, [
		{
			type: "text",
			text: JSON.stringify({ provider: "p", model: "m", output: [], images: [{ path, mimeType: "image/webp" }], stopReason: "stop" }),
		},
	]);
	const items = itemsOf([call(40, "call_g", GENERATE_TOOL, { provider: "p", model: "m" }), saved], undefined, {
		session: SESSION,
		machine: MACHINE,
	});
	const steps = items.find((item) => item.kind === "steps");
	assert.ok(steps?.kind === "steps");
	if (steps?.kind !== "steps") return;
	assert.deepEqual(steps.featuredImages?.map((image) => [image.name, image.mime]), [["direct.webp", "image/webp"]]);
	assert.equal(detailOf([call(40, "call_g", GENERATE_TOOL, {}), saved], "call_g")?.images, undefined);

	const blocks = result(43, "call_g2", GENERATE_TOOL, [{ type: "text", text: "Script completed" }, picture(43, 1)]);
	const blockItems = itemsOf([call(42, "call_g2", GENERATE_TOOL, {}), blocks], undefined, {
		session: SESSION,
		machine: MACHINE,
	});
	const blockSteps = blockItems.find((item) => item.kind === "steps");
	assert.ok(blockSteps?.kind === "steps");
	if (blockSteps?.kind !== "steps") return;
	assert.deepEqual(blockSteps.featuredImages?.map((image) => image.id), ["e-43-0-1"]);
	assert.deepEqual(displayableEntryImages(blocks).map((image) => image.id), ["e-43-0-1"]);
});

it("shows ordinary tool pictures in a step's detail and counts them on the step", () => {
	const read = call(50, "call_read", "read", { path: "/tmp/pic.png" });
	const shot = result(51, "call_read", "read", [
		{ type: "text", text: "Read the picture." },
		picture(51, 1, 0, "image/png", 120, 80),
	]);
	const items = itemsOf([read, shot]);
	const steps = items.find((item) => item.kind === "steps");
	assert.ok(steps?.kind === "steps");
	if (steps?.kind !== "steps") return;
	assert.equal(steps.steps[0]?.imageCount, 1);
	assert.equal(steps.featuredImages, undefined);
	const detail = detailOf([read, shot], "call_read");
	assert.deepEqual(detail?.images, [
		{ id: "e-51-0-1", mime: "image/png", width: 120, height: 80, source: { kind: "entry", entry: 51, message: 0, part: 1 } },
	]);
	assert.match(detail?.output ?? "", /Read the picture\./);
});

it("does not show generated pictures twice: their raw blocks stay out of the step's detail", () => {
	const path = "/home/ubuntu/.local/share/pi/uploads/s1/made.png";
	const script = call(60, "call_script", CODEMODE_TOOL, { code: "image(block)" });
	const settled = result(
		61,
		"call_script",
		CODEMODE_TOOL,
		[{ type: "text", text: "Script completed" }, picture(61, 1)],
		{
			calls: [
				{ id: 1, name: GENERATE_TOOL, args: "{}", status: "ok", subject: { images: [{ path, mimeType: "image/png" }] } },
			],
		},
	);
	const items = itemsOf([script, settled], undefined, { session: SESSION, machine: MACHINE });
	const steps = items.find((item) => item.kind === "steps");
	assert.ok(steps?.kind === "steps");
	if (steps?.kind !== "steps") return;
	assert.deepEqual(steps.featuredImages?.map((image) => image.name), ["made.png"]);
	assert.equal(steps.steps[0]?.imageCount, undefined);
	assert.equal(ordinaryResultImages(settled, CODEMODE_TOOL).length, 0);
	assert.equal(detailOf([script, settled], "call_script")?.images, undefined);
	// The raw block is still an askable part of that exact entry (ref-matched): a read that couldn't resolve the
	// machine falls back to showing it, so the route must serve it.
	assert.deepEqual(displayableEntryImages(settled).map((image) => image.id), ["e-61-0-1"]);
});

it("falls back to a codemode result's own image blocks when no saved file can be addressed", () => {
	const path = "/home/ubuntu/.local/share/pi/uploads/s1/made.png";
	const script = call(70, "call_script", CODEMODE_TOOL, { code: "image(block)" });
	const settled = result(
		71,
		"call_script",
		CODEMODE_TOOL,
		[{ type: "text", text: "Script completed" }, picture(71, 1)],
		{
			calls: [
				{ id: 1, name: GENERATE_TOOL, args: "{}", status: "ok", subject: { images: [{ path, mimeType: "image/png" }] } },
			],
		},
	);
	// Without a machine (its lookup failed or timed out) the saved file can't be addressed: the raw block shows.
	const unmachined = itemsOf([script, settled], undefined, { session: SESSION });
	const bare = unmachined.find((item) => item.kind === "steps");
	assert.ok(bare?.kind === "steps");
	if (bare?.kind !== "steps") return;
	assert.deepEqual(bare.featuredImages?.map((image) => image.id), ["e-71-0-1"]);
	assert.equal(bare.steps[0]?.imageCount, undefined);
	// It is not repeated in the step's detail, and stays askable through the checked entry route.
	assert.equal(ordinaryResultImages(settled, CODEMODE_TOOL).length, 0);
	assert.equal(detailOf([script, settled], "call_script")?.images, undefined);
	assert.deepEqual(displayableEntryImages(settled).map((image) => image.id), ["e-71-0-1"]);

	// With the machine known the saved file is featured instead, as before.
	const machined = itemsOf([script, settled], undefined, { session: SESSION, machine: MACHINE });
	const steps = machined.find((item) => item.kind === "steps");
	assert.ok(steps?.kind === "steps");
	if (steps?.kind !== "steps") return;
	assert.deepEqual(steps.featuredImages?.map((image) => image.name), ["made.png"]);
	assert.equal(steps.featuredImages?.some((image) => image.id === "e-71-0-1"), false);

	// A malformed saved record also falls back to the raw block rather than hiding the produced picture.
	const bad = result(72, "call_bad", CODEMODE_TOOL, [{ type: "text", text: "Script completed" }, picture(72, 1)], {
		calls: [
			{
				id: 1,
				name: GENERATE_TOOL,
				status: "ok",
				subject: { images: [{ path: "/home/ubuntu/.local/share/pi/uploads/s2/other.png", mimeType: "image/png" }] },
			},
		],
	});
	const badSteps = itemsOf([call(73, "call_bad", CODEMODE_TOOL, { code: "..." }), bad], undefined, {
		session: SESSION,
		machine: MACHINE,
	}).find((item) => item.kind === "steps");
	assert.ok(badSteps?.kind === "steps");
	if (badSteps?.kind !== "steps") return;
	assert.deepEqual(badSteps.featuredImages?.map((image) => image.id), ["e-72-0-1"]);
});

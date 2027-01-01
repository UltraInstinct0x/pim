// The script of Pim's diagram renderer: Pele draws a ```mermaid block's source to SVG, the way Pi Roam's page draws it,
// and answers an error (so the app keeps the source as code) for what it can't draw or won't show.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { it } from "node:test";
import { createContext, runInContext } from "node:vm";

const dir = new URL("../app/Sources/Diagrams/", import.meta.url);

/** The renderer's scripts, run as the app's JavaScriptCore runs them: Pele, then the script's own `pimDiagram`. */
function page(): { pimDiagram(source: string, maxWidth?: number): string } {
	const context = createContext({ console });
	runInContext(readFileSync(new URL("pele.global.js", dir), "utf8"), context);
	runInContext(readFileSync(new URL("diagram-renderer.js", dir), "utf8"), context);
	return context as unknown as { pimDiagram(source: string, maxWidth?: number): string };
}

/** The renderer over a stand-in Pele that answers `answer`, to see what the renderer's own checks refuse. */
function pageDrawing(answer: { svg: string; width: number; height: number; type: string }): { pimDiagram(source: string, maxWidth?: number): string } {
	const context = createContext({ console, pele: { detectType: () => "flowchart", render: () => answer } });
	runInContext(readFileSync(new URL("diagram-renderer.js", dir), "utf8"), context);
	return context as unknown as { pimDiagram(source: string, maxWidth?: number): string };
}

const renderer = page();
type Drawn = { svg: string; width: number; height: number; type: string; error?: undefined };
type Refused = { error: string; svg?: undefined };

function draw(source: string, maxWidth = 0): Drawn | Refused {
	return JSON.parse(renderer.pimDiagram(source, maxWidth));
}

it("draws the kinds of Mermaid Pi Roam's page draws", () => {
	const flow = draw("flowchart TD\n  A[Start] --> B{Ok?}");
	assert.equal(flow.type, "flowchart");
	assert.match(flow.svg, /^<svg xmlns="http:\/\/www.w3.org\/2000\/svg" class="pele pele-flowchart"/);
	assert.ok(flow.width > 0 && flow.height > 0);
	assert.doesNotMatch(flow.svg, /<script/i);

	const sequence = draw("sequenceDiagram\n  Alice->>Bob: Hi");
	assert.equal(sequence.type, "sequence");
	assert.match(sequence.svg, /Hi/);

	const pie = draw('pie title Pets\n  "Dogs": 386\n  "Cats": 85');
	assert.equal(pie.type, "pie");

	const klass = draw("classDiagram\n  class Animal\n  Animal : +int age");
	assert.equal(klass.type, "class");
});

it("leaves a source whose kind Pele knows as written, whatever its first line", () => {
	// Every one of these holds an arrow (`-->`) that once got a `graph TD` line stuck on the front of it.
	const cases: [string, string][] = [
		// A sequence message written with `-->` between two names.
		["sequenceDiagram\n  Alice-->Bob: Hi", "sequence"],
		// An arrow in a pie chart's title.
		['pie title A --> B\n  "X": 1', "pie"],
		// A class relation.
		["classDiagram\n  A <--> B", "class"],
		// A comment, an init directive and YAML front matter ahead of the diagram.
		["%% note\nflowchart TD\n  A --> B", "flowchart"],
		['%%{init: {"theme": "dark"}}%%\nflowchart TD\n  A --> B', "flowchart"],
		["---\ntitle: T\n---\nflowchart TD\n  A --> B", "flowchart"],
		// The kinds with a type line of their own.
		["graph TD\n  A --> B", "flowchart"],
		["flowchart TD\n  A --> B", "flowchart"],
	];
	for (const [source, type] of cases) {
		const drawn = draw(source);
		assert.equal(drawn.error, undefined, `${JSON.stringify(source)} should draw: ${drawn.error}`);
		assert.equal(drawn.type, type, JSON.stringify(source));
	}
});

it("gives a bare arrow flow the graph TD line, and only that", () => {
	const bare = draw("A[Start] --> B[End]");
	assert.equal(bare.type, "flowchart");

	// A comment ahead of a bare flow: Pele finds no kind, the arrow makes it a flow.
	const commented = draw("%% note\nA --> B");
	assert.equal(commented.error, undefined);
	assert.equal(commented.type, "flowchart");
});

it("draws a drawing wider than its column again to fit it", () => {
	const wide = "flowchart LR\n  A[Start] --> B[Middle] --> C[Finish] --> D[Later]";
	const natural = draw(wide);
	const fitted = draw(wide, 300);
	assert.ok(natural.width > 300, `natural width ${natural.width} should be wider than the column`);
	assert.ok(fitted.width <= 300, `fitted width ${fitted.width} should fit the column`);
	assert.ok(fitted.svg.startsWith("<svg "));
});

it("retries once with the repairs Pi Roam makes for model-written Mermaid", () => {
	// A pipe edge label with brackets in it: quoted, it parses.
	const pipe = draw("flowchart TD\n  A -->|open [Details]| B");
	assert.equal(pipe.type, "flowchart");
	assert.match(pipe.svg, /open \[Details\]/);
});

it("refuses what it can't draw or shouldn't show, so the source stays as code", () => {
	const plain = draw("not a diagram");
	assert.equal(typeof plain.error, "string");

	const empty = draw("");
	assert.equal(typeof empty.error, "string");

	// Whatever Pele made of a label with a script in it, no script reaches the app.
	const script = draw('graph TD\n  A["<script>alert(1)</script>"] --> B');
	assert.doesNotMatch(script.svg ?? "", /<script/i);
});

it("draws a diagram whose labels talk about HTML and JavaScript", () => {
	// A coding answer about scripts says `onclick=` and `javascript:` in its labels; the words are not markup.
	for (const label of ['A["onclick=save()"] --> B', 'A[" onClick=save()"] --> B', 'A["javascript:alert(1)"] --> B', 'A["<script>alert(1)</script>"] --> B']) {
		const drawn = draw(`graph TD\n  ${label}`);
		assert.equal(drawn.error, undefined, `${label} should draw: ${drawn.error}`);
		assert.equal(drawn.type, "flowchart");
	}
});

it("refuses SVG markup that carries script, a frame, an event handler or a script link", () => {
	const unsafe = [
		"<svg><script>alert(1)</script></svg>",
		'<svg><g onclick="alert(1)"><text>x</text></g></svg>',
		'<svg><rect onload = "x" /></svg>',
		'<svg><a href="javascript:alert(1)"><text>x</text></a></svg>',
		'<svg><a xlink:href="JavaScript:alert(1)"><text>x</text></a></svg>',
		'<svg><image href="data:image/png;base64,xx"/></svg>',
		"<svg><foreignObject><div>x</div></foreignObject></svg>",
	];
	for (const svg of unsafe) {
		const answer = JSON.parse(pageDrawing({ svg, width: 10, height: 10, type: "flowchart" }).pimDiagram("x"));
		assert.equal(typeof answer.error, "string", `${svg} should be refused`);
	}

	// The same words in a label are only words.
	const label = JSON.parse(pageDrawing({ svg: "<svg><text>onclick=save() javascript:alert(1)</text></svg>", width: 10, height: 10, type: "flowchart" }).pimDiagram("x"));
	assert.ok(label.svg.startsWith("<svg"));
});

it("refuses a drawing too tall to read or lay out, leaving its source as code", () => {
	// Four hundred chained nodes draw a flow 37261pt tall; an answer keeps the source as code instead.
	const chain = Array.from({ length: 400 }, (_, i) => `  n${i}[Node ${i}] --> n${i + 1}[Node ${i + 1}]`).join("\n");
	const huge = draw(`flowchart TD\n${chain}`, 300);
	assert.equal(typeof huge.error, "string");
	assert.match(huge.error!, /too tall/i);

	// A flow that fits draws as usual.
	const fit = draw("flowchart TD\n" + Array.from({ length: 10 }, (_, i) => `  n${i}[Node ${i}] --> n${i + 1}[Node ${i + 1}]`).join("\n"), 300);
	assert.equal(fit.error, undefined);
	assert.equal(fit.type, "flowchart");
	assert.ok(fit.height <= 12000);
});

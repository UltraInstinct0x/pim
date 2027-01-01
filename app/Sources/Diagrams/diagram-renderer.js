// The script inside Pim's diagram renderer: Pele (`pele.global.js`, the Mermaid-to-SVG renderer Pi Roam's own page
// draws with) turns the source of a ```mermaid block into SVG, which the app shows in a web view of its own. It runs in
// the app's JavaScriptCore context, with no page and no network.
//
// It does what Pi Roam's page does with a diagram, no more: a source that is not a diagram (or that draws something
// unsafe) is answered with `{ error }` so the app shows the source as code, and a source that fails is tried once more
// with the same two repairs Pi Roam's genui plugin makes for model-written Mermaid (a missing `graph TD` line, a pipe
// edge label with brackets in it).
(function (root) {
	"use strict";

	// As `@earendil-works/elanor-markdown` draws Mermaid for Pi Roam's page: 14px, links to the web, no pictures.
	var OPTIONS = {
		fontSize: 14,
		linkSchemes: ["http", "https", "mailto"],
		images: false,
		fontFamily: "-apple-system",
		fontFamilyMono: "ui-monospace",
	};

	// A drawing taller than about thirteen phone screens is unreadable and makes a web view too big to lay out: its
	// source stays as code instead.
	var MAX_HEIGHT = 12000;

	// Markup the renderer should never have made: Pele escapes labels and links, and this checks the SVG's own tags
	// and attributes after it — never the words inside a label, which may well talk about scripts.
	var UNSAFE_ELEMENT = /^<(?:script|foreignObject|iframe)\b/i;
	var UNSAFE_SCHEME = /^\s*(?:javascript|vbscript|data)\s*:/i;

	// Flowchart arrows. The lookahead keeps a sequence diagram's `-->>` message from passing as one.
	var ARROW = /-->(?!>)|==>|-\.->/;

	/**
	 * A source that omits its type line (`A --> B` alone) has no kind for Pele to detect. The commonest such source is
	 * a flowchart without `graph TD`: give it that line; anything else is left alone rather than guessed at.
	 */
	function ensureFlowchartKind(source) {
		var trimmed = source.trim();
		if (detectKind(trimmed)) return source;
		return ARROW.test(trimmed) ? "graph TD\n" + trimmed : source;
	}

	/**
	 * Does Pele know this source's kind? Its own look skips `%%` comments, `%%{init}%%` directives and YAML front
	 * matter before it matches a type, so a source it recognizes is drawn as written.
	 */
	function detectKind(text) {
		try {
			return root.pele.detectType(text) !== null;
		} catch (error) {
			return false;
		}
	}

	/**
	 * A pipe edge label that holds a bracket or an @ (as in `A -->|open [Details]| B`) is read as node syntax and fails
	 * to parse; quoting the label draws it as written.
	 */
	function repairPipeLabels(source) {
		return source.replace(/\|([^|\n"]*[\[\]@][^|\n"]*)\|/g, function (_, label) {
			return '|"' + label.trim() + '"|';
		});
	}

	/** Do any of the SVG's tags or attributes carry script, a frame or an event handler? Labels are not markup. */
	function unsafeMarkup(svg) {
		var tags = svg.match(/<\/?[A-Za-z][^>]*>/g) || [];
		for (var i = 0; i < tags.length; i += 1) {
			var tag = tags[i];
			if (UNSAFE_ELEMENT.test(tag)) return true;
			var body = tag.replace(/^<\/?[A-Za-z][^\s/>]*/, "").replace(/\/?>$/, "");
			var attributes = /([^\s=/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
			var attribute;
			while ((attribute = attributes.exec(body)) !== null) {
				var name = attribute[1].toLowerCase();
				var value = attribute[2] ?? attribute[3] ?? attribute[4] ?? "";
				if (/^on[a-z]+$/.test(name)) return true;
				if ((name === "href" || name === "xlink:href" || name === "src") && UNSAFE_SCHEME.test(value)) return true;
			}
		}
		return false;
	}

	/** One draw of `source`, fitted to `maxWidth` points when it is wider than that column; `{ error }` when it fails. */
	function draw(source, maxWidth) {
		try {
			var drawn = root.pele.render(source, OPTIONS);
			if (maxWidth > 0 && drawn.width > maxWidth) {
				drawn = root.pele.render(source, Object.assign({}, OPTIONS, { maxWidth: Math.floor(maxWidth) }));
			}
			if (typeof drawn.svg !== "string" || drawn.svg === "") return { error: "Pele drew nothing" };
			if (typeof drawn.width !== "number" || typeof drawn.height !== "number" || !(drawn.width > 0) || !(drawn.height > 0)) {
				return { error: "Pele drew no size" };
			}
			if (drawn.height > MAX_HEIGHT) return { error: "The drawing is too tall" };
			if (unsafeMarkup(drawn.svg)) return { error: "The drawing was refused" };
			return { svg: drawn.svg, width: drawn.width, height: drawn.height, type: drawn.type };
		} catch (error) {
			return { error: String(error && error.message ? error.message : error) };
		}
	}

	/**
	 * The source drawn as SVG, or why it could not be: `{ svg, width, height, type }` or `{ error }` as JSON, which is
	 * what the app reads back from `call(withArguments:)`.
	 */
	function pimDiagram(source, maxWidth) {
		var text = typeof source === "string" ? source : "";
		var declared = ensureFlowchartKind(text);
		var drawn = draw(declared, maxWidth);
		if (drawn.error) {
			var repaired = repairPipeLabels(declared);
			if (repaired !== declared) drawn = draw(repaired, maxWidth);
		}
		return JSON.stringify(drawn);
	}

	root.pimDiagram = pimDiagram;
})(typeof globalThis !== "undefined" ? globalThis : this);

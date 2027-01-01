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
	var UNSAFE_ELEMENT = /^(?:script|foreignObject|iframe)$/i;
	// Attributes that carry a URL the web view would follow, and the schemes that run something (or embed bytes).
	var URL_ATTRIBUTE = /^(?:href|xlink:href|src|action|formaction)$/i;
	var UNSAFE_SCHEME = /^(?:javascript|vbscript|data):/;

	// Flowchart arrows. The lookahead keeps a sequence diagram's `-->>` message from passing as one.
	var ARROW = /-->(?!>)|==>|-\.->/;

	/**
	 * A source that omits its type line (`A --> B` alone) has no kind for Pele to detect. The commonest such source is
	 * a flowchart without `graph TD`: give it that line; anything else is left alone rather than guessed at.
	 */
	function ensureFlowchartKind(source) {
		var trimmed = source.trim();
		if (detectKind(trimmed)) return source;
		if (!ARROW.test(trimmed)) return source;
		// YAML front matter stays first: the type line goes after its closing `---`.
		var lines = trimmed.split("\n");
		if (lines.length >= 3 && lines[0].trim() === "---") {
			for (var i = 1; i < lines.length; i += 1) {
				if (lines[i].trim() === "---") {
					return lines.slice(0, i + 1).join("\n") + "\ngraph TD\n" + lines.slice(i + 1).join("\n");
				}
			}
		}
		return "graph TD\n" + trimmed;
	}

	/**
	 * Does Pele know this source's kind? Its own look skips `%%` comments, `%%{init}%%` directives and YAML front
	 * matter before it matches a type, so a source it recognizes is drawn as written. Only a type name counts: an
	 * answer that is not a string (a different Pele, or none) leaves the source as written too.
	 */
	function detectKind(text) {
		try {
			var kind = root.pele.detectType(text);
			return typeof kind === "string" && kind !== "";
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

	/** The SVG's tags, one by one: from `<` to its `>`, with a quote in an attribute value not ending a tag early. */
	function tagsOf(svg) {
		var tags = [];
		var at = 0;
		while (at < svg.length) {
			var open = svg.indexOf("<", at);
			if (open === -1) break;
			var quote = "";
			var close = open + 1;
			for (; close < svg.length; close += 1) {
				var ch = svg.charAt(close);
				if (quote) {
					if (ch === quote) quote = "";
				} else if (ch === '"' || ch === "'") {
					quote = ch;
				} else if (ch === ">") {
					break;
				}
			}
			if (close >= svg.length) break;
			tags.push(svg.slice(open, close + 1));
			at = close + 1;
		}
		return tags;
	}

	/**
	 * An attribute value as the web view reads it: character references decoded and spaces and control characters
	 * dropped, lower-cased — so `java&#115;cript:` and `java\tscript:` read as `javascript:`.
	 */
	function compact(value) {
		return String(value)
			.replace(/&#x([0-9a-f]+);?/gi, function (_, hex) { return String.fromCharCode(parseInt(hex, 16)); })
			.replace(/&#([0-9]+);?/g, function (_, number) { return String.fromCharCode(parseInt(number, 10)); })
			.replace(/&(amp|lt|gt|quot|apos|colon|tab|newline);/gi, function (_, name) {
				return { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", colon: ":", tab: " ", newline: " " }[name.toLowerCase()];
			})
			.replace(/[\u0000-\u0020\u007f]+/g, "")
			.toLowerCase();
	}

	/**
	 * Do any of the SVG's tags or attributes carry script, a frame, an event handler or a script link? Labels are
	 * not markup: the tags and their attributes are checked, never the words between them.
	 */
	function unsafeMarkup(svg) {
		var tags = tagsOf(svg);
		for (var i = 0; i < tags.length; i += 1) {
			var tag = tags[i];
			var head = /^<\/?\s*([A-Za-z][^\s/>]*)/.exec(tag);
			if (!head) continue;
			var name = head[1].toLowerCase();
			var local = name.slice(name.lastIndexOf(":") + 1);
			if (UNSAFE_ELEMENT.test(local)) return true;
			var body = tag.slice(head[0].length).replace(/\/?\s*>$/, "");
			var attributes = /([^\s=/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]*)))?/g;
			var attribute;
			while ((attribute = attributes.exec(body)) !== null) {
				var attributeName = attribute[1].toLowerCase();
				var value = attribute[2] ?? attribute[3] ?? attribute[4] ?? "";
				if (/^on[a-z]+$/.test(attributeName)) return true;
				if (URL_ATTRIBUTE.test(attributeName) && UNSAFE_SCHEME.test(compact(value))) return true;
				if (attributeName === "style" && /(?:javascript|vbscript|data):/.test(compact(value))) return true;
			}
		}
		// A `<style>` element holds CSS, not a label: no script URL in it either.
		var styles = svg.match(/<style\b[^>]*>[\s\S]*?<\/style\s*>/gi) || [];
		for (var s = 0; s < styles.length; s += 1) {
			if (/(?:javascript|vbscript):/.test(compact(styles[s]))) return true;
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

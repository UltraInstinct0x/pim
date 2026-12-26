// A document's checkboxes as steps, with the headings they stand under. Plain text work, for the server and the page.

/** A checkbox line: what is before its mark, the mark, what is between, its words. */
export const STEP = /^(\s*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\]\s+)(.+?)\s*$/;

export type Line =
	| { readonly kind: "heading"; readonly line: number; readonly text: string }
	| { readonly kind: "step"; readonly line: number; readonly text: string; readonly done: boolean; readonly depth: number };

/** `markdown`'s steps in order, each heading that has some before them; checkboxes inside a code block are none. */
export function linesOf(markdown: string): Line[] {
	const lines: Line[] = [];
	let heading: Line | undefined;
	let code = false;
	for (const [line, source] of markdown.split("\n").entries()) {
		if (source.trimStart().startsWith("```")) code = !code;
		if (code) continue;
		const title = /^#{1,6}\s+(.+?)\s*$/.exec(source);
		if (title !== null) heading = { kind: "heading", line, text: plain(title[1]!) };
		const step = STEP.exec(source);
		if (step === null) continue;
		if (heading !== undefined) lines.push(heading);
		heading = undefined;
		const indent = source.length - source.trimStart().length;
		lines.push({ kind: "step", line, text: step[4]!, done: step[2] !== " ", depth: Math.min(3, Math.ceil(indent / 4)) });
	}
	return lines;
}

function plain(text: string): string {
	return text.replace(/[*_`]/g, "");
}

// The shape of the Ask plugin's `howaboua.ask.questions` request (its `inbox/request.ts`), stood in for the tests: the
// list of prompts with choices an `ask` tool raises, and the responses it is answered with.

import { arr, bool, invalid, obj, opt, participant, str, type Static } from "@earendil-works/pi-roam/v1";
import { askPlugin } from "./plugin.ts";

const choice = obj({ label: str({ min: 1 }), description: opt(str()) });
const prompt = obj({
	title: str({ min: 1 }),
	body: opt(str()),
	multiple: opt(bool()),
	choices: opt(arr(choice)),
});
const response = obj({
	selections: arr(str()),
	other: opt(str()),
	comment: opt(str()),
});
const requestInput = obj({
	handoff: bool(),
	allowOther: bool(),
	prompts: arr(
		obj({
			title: str({ min: 1 }),
			body: opt(str()),
			multiple: bool(),
			choices: arr(choice),
		}),
		{ min: 1 },
	),
});
const askAnswer = obj({ responses: arr(response) });
export type AskInput = Static<typeof requestInput>;
export type AskAnswer = Static<typeof askAnswer>;

function validateAnswer({ prompts }: AskInput, { responses }: AskAnswer): void {
	if (responses.length !== prompts.length) throw invalid("args", `Provide exactly ${prompts.length} answers in prompt order.`);
	for (const [at, { multiple, choices }] of prompts.entries()) {
		const { selections, other, comment } = responses[at]!;
		const count = selections.length + Number(other !== undefined);
		if (!count && !comment?.trim()) throw invalid("args", `Answer ${at + 1}: supply a selection, other or comment.`);
		if (!multiple && count > 1) throw invalid("args", `Answer ${at + 1}: choose only one selection or other.`);
		if (!selections.every((label) => choices.some((one) => one.label === label)))
			throw invalid("args", `Answer ${at + 1}: selections must match choice labels.`);
	}
}

export const AskRequest = askPlugin.request("questions", {
	version: 1,
	input: requestInput,
	answer: askAnswer,
	workerRaise: true,
	raisedBy: "agents",
	notice: false,
	answeredBy: { atLeast: participant },
	title: "Ask",
	describe: ({ prompts, handoff }) =>
		(handoff ? "Human action needed: " : "") +
		prompts[0]!.title +
		(prompts.length > 1 ? ` (+${prompts.length - 1})` : ""),
	validateAnswer,
});

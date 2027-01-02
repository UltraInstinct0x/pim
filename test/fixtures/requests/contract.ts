// The installed plugins' request types, in the shapes Pim maps to native forms (their replies validate as the real
// plugins' do). Test-only: the names and schemas match howaboua.ask, howaboua.routines, howaboua.bots and
// badlogic.discord, so Pim's form mapping is exercised under the same type names.

import { arr, bool, editor, invalid, obj, opt, participant, plugin, str } from "@earendil-works/pi-roam/v1";

const choice = obj({ label: str({ min: 1 }), description: opt(str()) });
const askPrompt = obj({
	title: str({ min: 1 }),
	body: opt(str()),
	multiple: bool(),
	choices: arr(choice),
});
const askResponse = obj({ selections: arr(str()), other: opt(str()), comment: opt(str()) });

function answerProblem(prompt: { multiple: boolean; choices: { label: string }[] }, answer: { selections: string[]; other?: string; comment?: string }, allowOther: boolean) {
	const count = answer.selections.length + Number(answer.other !== undefined);
	if (!count && !answer.comment?.trim()) return "supply a selection, other or comment";
	if (!prompt.multiple && count > 1) return "choose only one selection or other";
	if (new Set(answer.selections).size !== answer.selections.length) return "do not repeat choice labels";
	if (!answer.selections.every((label) => prompt.choices.some((item) => item.label === label)))
		return "selections must match choice labels";
	if (answer.other !== undefined && !allowOther && (prompt.choices.length || !answer.other.trim())) return "Other is unavailable";
	return undefined;
}

export const AskRequest = plugin("howaboua.ask").request("questions", {
	version: 1,
	input: obj({
		handoff: bool(),
		allowOther: bool(),
		prompts: arr(askPrompt, { min: 1 }),
	}),
	answer: obj({ responses: arr(askResponse) }),
	workerRaise: true,
	raisedBy: "agents",
	answeredBy: { atLeast: participant },
	title: "Ask",
	describe: ({ prompts, handoff }) =>
		(handoff ? "Human action needed: " : "") + prompts[0]!.title + (prompts.length > 1 ? ` (+${prompts.length - 1})` : ""),
	validateAnswer: ({ prompts, allowOther }, { responses }) => {
		if (responses.length !== prompts.length) throw invalid("args", `Provide exactly ${prompts.length} answers in prompt order.`);
		for (const [index, prompt] of prompts.entries()) {
			const problem = answerProblem(prompt, responses[index]!, allowOther);
			if (problem) throw invalid("args", `Answer ${index + 1}: ${problem}.`);
		}
	},
});

export const Suggestion = plugin("howaboua.routines").request("suggestion", {
	version: 1,
	input: obj({ name: str(), schedule: str(), why: str(), prompt: str(), script: str() }),
	answer: obj({}),
	workerRaise: true,
	raisedBy: "agents",
	answeredBy: { atLeast: editor },
	title: "A routine for you",
	describe: ({ name }) => `Start the routine "${name}"`,
});

export const BotQuestion = plugin("howaboua.bots").request("question", {
	version: 1,
	input: obj({ job: str(), title: str(), question: str() }),
	answer: obj({ text: str({ min: 1, max: 4000 }) }),
	workerRaise: true,
	raisedBy: "agents",
	answeredBy: { atLeast: editor },
	title: "A bot has a question",
	describe: ({ title }) => `Answer about "${title}"`,
});

export const NewBot = plugin("howaboua.bots").request("new-bot", {
	version: 1,
	input: obj({ name: str(), about: str() }),
	answer: obj({}),
	workerRaise: true,
	raisedBy: "agents",
	answeredBy: { atLeast: editor },
	title: "A new bot",
	describe: ({ name, about }) => `Make a bot called ${name} (${about})`,
});

export const DiscordPost = plugin("badlogic.discord").request("post", {
	version: 1,
	input: obj({
		connector: str(),
		bot: str(),
		serverName: str(),
		channel: str(),
		channelName: str(),
		parentName: opt(str()),
		replyTo: opt(obj({ message: str(), author: str(), text: str() })),
		text: str({ min: 1, max: 2000 }),
		names: arr(obj({ mention: str(), name: str() })),
	}),
	answer: obj({ connector: str(), channel: str(), replyTo: opt(str()), text: str({ min: 1, max: 2000 }) }),
	workerRaise: true,
	raisedBy: "agents",
	answeredBy: { atLeast: participant },
	title: "Post to Discord",
	describe: ({ channelName, serverName, bot, text }) =>
		`Post to #${channelName} (${serverName}) as the bot ${bot}: ${text.slice(0, 200)}`,
	waiting: "Waiting for a person to confirm the post",
	validateAnswer: (asked, answer) => {
		if (answer.connector !== asked.connector || answer.channel !== asked.channel || answer.replyTo !== asked.replyTo?.message)
			throw invalid("args", "discord: the answer names another place than the one asked about");
		if (answer.text.trim() === "") throw invalid("args", "discord: nothing to post");
	},
});

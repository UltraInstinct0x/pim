// Custom requests that wait for the person, as typed forms the iPhone app can draw. The plugin keeps the mapping for
// the plugins installed on this Pi: the shapes they ask for (howaboua.ask's multi-question form, routines'
// suggestion, bots' question and new-bot idea, a Discord post) become a small fixed form language (choices, multi,
// free text, confirm, edit), and the app's answer becomes the JSON the request type's own answer schema expects.
// Unknown request types stay answerable only in Pi Roam.

import { invalid, type JsonValue } from "@earendil-works/pi-roam/v1";

/** A line of context beside a form: a schedule, a prompt, a script, a quoted message. */
export type FormDetail = {
	readonly label?: string;
	readonly text: string;
	readonly code?: boolean;
};

/** One choice of an ask prompt. */
export type FormChoice = {
	readonly label: string;
	readonly description?: string;
};

/** One question of an ask form. */
export type FormPrompt = {
	readonly title: string;
	readonly body?: string;
	readonly multiple: boolean;
	readonly choices: readonly FormChoice[];
};

/** What the app draws for a request. */
export type WaitingForm =
	| {
			readonly kind: "ask";
			readonly canAnswer: boolean;
			readonly handoff: boolean;
			readonly allowOther: boolean;
			readonly prompts: readonly FormPrompt[];
			readonly submit: string;
			readonly decline: string;
	  }
	| {
			readonly kind: "text";
			readonly canAnswer: boolean;
			readonly details: readonly FormDetail[];
			readonly placeholder: string;
			readonly submit: string;
			readonly decline: string;
	  }
	| {
			readonly kind: "confirm";
			readonly canAnswer: boolean;
			readonly details: readonly FormDetail[];
			readonly submit: string;
			readonly decline: string;
	  }
	| {
			readonly kind: "edit";
			readonly canAnswer: boolean;
			readonly details: readonly FormDetail[];
			readonly text: string;
			readonly submit: string;
			readonly decline: string;
	  };

/** A form and, when the request reads better with its own words, the words for the card's heading. */
export type FormFor = {
	readonly form: WaitingForm;
	readonly question?: string;
	readonly why?: string;
};

/** The answer the app sends for a form it drew. */
export type FormAnswer =
	| {
			readonly kind: "ask";
			readonly responses: readonly {
				readonly selections: readonly string[];
				readonly other?: string;
				readonly comment?: string;
			}[];
	  }
	| { readonly kind: "text"; readonly text: string }
	| { readonly kind: "confirm" }
	| { readonly kind: "edit"; readonly text: string };

type Shape = Record<string, unknown>;

function record(value: unknown): Shape | undefined {
	return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Shape) : undefined;
}

function string(value: unknown): string | undefined {
	return typeof value === "string" ? value : undefined;
}

function detail(label: string | undefined, text: string, code = false): FormDetail {
	return { ...(label === undefined || label === "" ? {} : { label }), text, ...(code ? { code: true } : {}) };
}

/** The form for request `type` with `input`, or `undefined` when this plugin has no native form for it. */
export function formOf(type: string, input: unknown, canAnswer: boolean): FormFor | undefined {
	const shape = record(input);
	if (shape === undefined) return undefined;
	switch (type) {
		case "howaboua.ask.questions":
			return askForm(shape, canAnswer);
		case "howaboua.routines.suggestion":
			return suggestionForm(shape, canAnswer);
		case "howaboua.bots.question":
			return botQuestionForm(shape, canAnswer);
		case "howaboua.bots.new-bot":
			return newBotForm(shape, canAnswer);
		case "badlogic.discord.post":
			return discordForm(shape, canAnswer);
		default:
			return undefined;
	}
}

function askForm(shape: Shape, canAnswer: boolean): FormFor | undefined {
	const prompts: FormPrompt[] = [];
	if (!Array.isArray(shape.prompts) || shape.prompts.length === 0) return undefined;
	for (const raw of shape.prompts) {
		const prompt = record(raw);
		const title = string(prompt?.title);
		if (prompt === undefined || title === undefined) return undefined;
		if (!Array.isArray(prompt.choices)) return undefined;
		const choices: FormChoice[] = [];
		for (const rawChoice of prompt.choices) {
			const choice = record(rawChoice);
			const label = string(choice?.label);
			if (choice === undefined || label === undefined) return undefined;
			const description = string(choice.description);
			choices.push({ label, ...(description === undefined || description === "" ? {} : { description }) });
		}
		const body = string(prompt.body);
		prompts.push({
			title,
			...(body === undefined || body === "" ? {} : { body }),
			multiple: prompt.multiple === true,
			choices,
		});
	}
	const handoff = shape.handoff === true;
	return {
		form: {
			kind: "ask",
			canAnswer,
			handoff,
			allowOther: shape.allowOther !== false,
			prompts,
			submit: handoff ? "Resume agent" : "Submit",
			decline: "Decline",
		},
	};
}

function suggestionForm(shape: Shape, canAnswer: boolean): FormFor | undefined {
	const schedule = string(shape.schedule);
	const prompt = string(shape.prompt);
	const script = string(shape.script);
	if (schedule === undefined || prompt === undefined || script === undefined) return undefined;
	const details: FormDetail[] = [detail("Schedule", schedule)];
	if (prompt !== "") details.push(detail(script === "" ? "Tells the agent" : "Tells the agent when the script finds something", prompt));
	if (script !== "") details.push(detail("Script", script, true));
	return {
		form: {
			kind: "confirm",
			canAnswer,
			details,
			submit: "Start it",
			decline: "No thanks",
		},
	};
}

function botQuestionForm(shape: Shape, canAnswer: boolean): FormFor | undefined {
	const question = string(shape.question);
	if (question === undefined) return undefined;
	return {
		form: {
			kind: "text",
			canAnswer,
			details: [],
			placeholder: "Your answer",
			submit: "Send",
			decline: "Go on without me",
		},
	};
}

function newBotForm(shape: Shape, canAnswer: boolean): FormFor | undefined {
	const name = string(shape.name);
	const about = string(shape.about);
	if (name === undefined || about === undefined) return undefined;
	return {
		form: {
			kind: "confirm",
			canAnswer,
			details: [detail("Bot", name), detail("About", about)],
			submit: "Make it",
			decline: "No thanks",
		},
	};
}

function discordForm(shape: Shape, canAnswer: boolean): FormFor | undefined {
	const connector = string(shape.connector);
	const bot = string(shape.bot);
	const serverName = string(shape.serverName);
	const channelName = string(shape.channelName);
	const text = string(shape.text);
	if (
		connector === undefined ||
		bot === undefined ||
		serverName === undefined ||
		channelName === undefined ||
		text === undefined
	)
		return undefined;
	const parentName = string(shape.parentName);
	const details: FormDetail[] = [detail(undefined, `It appears as the bot ${bot}, not as you.`)];
	const reply = record(shape.replyTo);
	if (reply !== undefined) {
		const author = string(reply.author);
		const replyText = string(reply.text);
		if (author !== undefined && replyText !== undefined) details.push(detail(`In reply to ${author}:`, replyText));
	}
	return {
		question: `Post to #${channelName}${parentName === undefined || parentName === "" ? "" : ` in ${parentName}`} (${serverName})`,
		form: {
			kind: "edit",
			canAnswer,
			details,
			text,
			submit: "Post",
			decline: "Decline",
		},
	};
}

/** Checks the app's form answer; refuses anything that isn't one of its shapes. */
export function parseFormAnswer(value: unknown): FormAnswer {
	const shape = record(value);
	if (shape === undefined) throw invalid("args", "ios: a form answer is needed");
	switch (shape.kind) {
		case "ask": {
			if (!Array.isArray(shape.responses)) throw invalid("args", "ios: `responses` is needed");
			if (shape.responses.length > 100) throw invalid("args", "ios: too many answers");
			const responses = shape.responses.map((raw, index) => {
				const response = record(raw);
				if (response === undefined || !Array.isArray(response.selections))
					throw invalid("args", `ios: response ${index + 1} needs its selections`);
				if (response.selections.length > 100 || !response.selections.every((item) => typeof item === "string"))
					throw invalid("args", `ios: response ${index + 1} has bad selections`);
				const other = response.other;
				if (other !== undefined && typeof other !== "string")
					throw invalid("args", `ios: response ${index + 1} has a bad other`);
				const comment = response.comment;
				if (comment !== undefined && typeof comment !== "string")
					throw invalid("args", `ios: response ${index + 1} has a bad comment`);
				if ((other?.length ?? 0) > 20_000 || (comment?.length ?? 0) > 20_000)
					throw invalid("args", `ios: response ${index + 1} is too long`);
				return {
					selections: response.selections as readonly string[],
					...(other === undefined ? {} : { other }),
					...(comment === undefined ? {} : { comment }),
				};
			});
			return { kind: "ask", responses };
		}
		case "text":
		case "edit": {
			const text = string(shape.text);
			if (text === undefined) throw invalid("args", "ios: `text` is needed");
			if (text.length > 100_000) throw invalid("args", "ios: the answer is too long");
			return { kind: shape.kind, text };
		}
		case "confirm":
			return { kind: "confirm" };
		default:
			throw invalid("args", "ios: unknown form answer");
	}
}

/** The JSON answer request type `type` expects, from the app's form answer. */
export function rawAnswerOf(type: string, input: unknown, form: FormAnswer): JsonValue {
	switch (form.kind) {
		case "ask": {
			if (type !== "howaboua.ask.questions") throw invalid("args", "ios: this form doesn't take an ask answer");
			return {
				responses: form.responses.map((response) => ({
					selections: [...response.selections],
					...(response.other === undefined ? {} : { other: response.other }),
					...(response.comment === undefined ? {} : { comment: response.comment }),
				})),
			};
		}
		case "text": {
			if (type !== "howaboua.bots.question") throw invalid("args", "ios: this form doesn't take a text answer");
			return { text: form.text };
		}
		case "confirm": {
			if (type !== "howaboua.routines.suggestion" && type !== "howaboua.bots.new-bot")
				throw invalid("args", "ios: this form doesn't take a confirmation");
			return {};
		}
		case "edit": {
			if (type !== "badlogic.discord.post") throw invalid("args", "ios: this form doesn't take an edited text");
			const shape = record(input);
			const connector = string(shape?.connector);
			const channel = string(shape?.channel);
			if (connector === undefined || channel === undefined)
				throw invalid("args", "ios: this post is missing where it goes");
			const reply = record(shape?.replyTo);
			const replyTo = string(reply?.message);
			if (reply !== undefined && replyTo === undefined)
				throw invalid("args", "ios: this post's reply is unreadable");
			return {
				connector,
				channel,
				...(replyTo === undefined ? {} : { replyTo }),
				text: form.text,
			};
		}
	}
}

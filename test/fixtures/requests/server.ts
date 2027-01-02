import { defineFacet } from "@earendil-works/pi-roam/v1";
import { serveRequestTypes } from "@earendil-works/pi-roam/v1/server";
import { AskRequest, BotQuestion, DiscordPost, NewBot, Suggestion } from "./contract.ts";

export default defineFacet((_host, facet) => {
	serveRequestTypes(facet, [AskRequest, Suggestion, BotQuestion, NewBot, DiscordPost]);
});

import { defineFacet } from "@earendil-works/pi-roam/v1";
import { serveRequestTypes } from "@earendil-works/pi-roam/v1/server";
import { AskRequest } from "./request.ts";

export default defineFacet((_host, facet) => {
	serveRequestTypes(facet, [AskRequest]);
});

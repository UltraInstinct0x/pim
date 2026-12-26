// Pim on the page: an app of Pi Roam's made for a phone. What it shows is live, straight from Pi's own objects.

import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import { appView } from "@earendil-works/pi-roam/v1/web";
import { PimApp } from "./contract.ts";
import { messages } from "./messages.ts";
import { PimAppView } from "./web/app.tsx";
import { PimIcon } from "./web/icon.tsx";
import { pimRoute } from "./web/route.ts";

export default defineFacet((_host, self) => {
	appView(self, { id: PimApp, title: messages.message("app"), icon: PimIcon, component: PimAppView, route: pimRoute, chrome: "app" });
	self.contribute(Translations, messages.translations);
});

// Apps live on the page, not the server: Pim, a phone-first app of Pi Roam's, and the unlisted app that publishes only
// the user's launcher entries to the Pim iPhone app.

import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import { Apps, AppsIcon, appView, homePath, useMessageText, useRegistry } from "@earendil-works/pi-roam/v1/web";
import { useEffect } from "react";
import { PimApp } from "./contract.ts";
import { messages } from "./messages.ts";
import { iosPlugin } from "./plugin.ts";
import { PimAppView } from "./web/app.tsx";
import { PimIcon } from "./web/icon.tsx";
import { pimRoute } from "./web/route.ts";

export default defineFacet((_host, self) => {
	appView(self, { id: PimApp, title: messages.message("app"), icon: PimIcon, component: PimAppView, route: pimRoute, chrome: "app" });
	appView(self, {
		id: iosPlugin.app("catalog"),
		title: messages.message("app"),
		icon: AppsIcon,
		listed: false,
		component: Catalog,
	});
	self.contribute(Translations, messages.translations);
});

function Catalog() {
	const apps = useRegistry(Apps);
	const text = useMessageText();
	useEffect(() => {
		if (!apps) return;
		const entries = [...apps.byId.values()]
			.filter(({ value }) => value.listed)
			.map(({ value }) => ({ id: value.id, title: text(value.title), path: homePath([], value.id) }));
		const page = window as Window & {
			webkit?: { messageHandlers?: { pimCatalog?: { postMessage(value: typeof entries): void } } };
		};
		page.webkit?.messageHandlers?.pimCatalog?.postMessage(entries);
	}, [apps, text]);
	return null;
}

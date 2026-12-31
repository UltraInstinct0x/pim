// Apps live on the page, not the server. This unlisted app publishes only the user's launcher entries.
import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import { Apps, AppsIcon, appView, homePath, useMessageText, useRegistry } from "@earendil-works/pi-roam/v1/web";
import { useEffect } from "react";
import { iosPlugin } from "./plugin.ts";

const messages = iosPlugin.messages({ en: { title: "Pim" } });

export default defineFacet((_host, self) => {
	self.contribute(Translations, messages.translations);
	appView(self, {
		id: iosPlugin.app("catalog"),
		title: messages.message("title"),
		icon: AppsIcon,
		listed: false,
		component: Catalog,
	});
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

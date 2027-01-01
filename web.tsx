// Apps live on the page, not the server: Pim, a phone-first app of Pi Roam's, the unlisted app that publishes only
// the user's launcher entries to the Pim iPhone app, and the board app.
import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import { Apps, AppsIcon, appView, homePath, useMessageText, useRegistry, ViewColumn2Icon } from "@earendil-works/pi-roam/v1/web";
import { useEffect } from "react";
import { BoardAppView } from "./board-app.tsx";
import { BoardApp } from "./board-contract.ts";
import { boardRoute } from "./board-route.ts";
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
	// The board, a listed app: Switch app, the corner button's menu and the app tiles offer it, and a place may open
	// with it (Opens with). Its own piece is drawn in its main area.
	appView(self, {
		id: BoardApp,
		title: messages.message("board"),
		icon: ViewColumn2Icon,
		component: BoardAppView,
		route: boardRoute,
		settingsPiece: "settings",
	});
	// The plugin's one catalog (`khosla.ios`): Pim's title and the board's texts, never a second catalog in the same
	// namespace (the host reports a conflict and resolves messages from the first declaration alone).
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

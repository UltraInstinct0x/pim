// Apps live on the page, not the server: this one draws the launcher's entries for Pim, and the board app.
import { defineFacet, Translations } from "@earendil-works/pi-roam/v1";
import { Apps, AppsIcon, appView, homePath, useMessageText, useRegistry, ViewColumn2Icon } from "@earendil-works/pi-roam/v1/web";
import { useEffect } from "react";
import { BoardAppView } from "./board-app.tsx";
import { BoardApp } from "./board-contract.ts";
import { boardMessages } from "./board-messages.ts";
import { boardRoute } from "./board-route.ts";
import { iosPlugin } from "./plugin.ts";

const messages = iosPlugin.messages({ en: { title: "Pim" } });

export default defineFacet((_host, self) => {
	self.contribute(Translations, [...messages.translations, ...boardMessages.translations]);
	appView(self, {
		id: iosPlugin.app("catalog"),
		title: messages.message("title"),
		icon: AppsIcon,
		listed: false,
		component: Catalog,
	});
	// The board, a listed app: Switch app, the corner button's menu and the app tiles offer it, and a place may open
	// with it (Opens with). Its own piece is drawn in its main area.
	appView(self, {
		id: BoardApp,
		title: boardMessages.message("app"),
		icon: ViewColumn2Icon,
		component: BoardAppView,
		route: boardRoute,
		settingsPiece: "settings",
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

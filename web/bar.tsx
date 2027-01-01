import { ChevronLeftIcon, useMessages } from "@earendil-works/pi-roam/v1/web";
import type { ReactNode } from "react";
import { messages } from "../messages.ts";
import { useGo } from "./go.ts";
import styles from "./pim.module.css";
import { HOME } from "./route.ts";

/** The top of a screen that was opened from another: back, its name, what can be done with it. */
export function Bar({ title, end }: { readonly title: ReactNode; readonly end?: ReactNode }) {
	return (
		<header className={styles.bar}>
			<BackButton />
			<h1>{title}</h1>
			<span className={styles.barEnd}>{end}</span>
		</header>
	);
}

/** Back to where this screen was opened from; Home, when it was opened by a link. */
export function useBack(): () => void {
	const { replace } = useGo();
	return () => (globalThis.navigation?.canGoBack === true ? history.back() : replace(HOME));
}

export function BackButton() {
	const { t } = useMessages(messages);
	const back = useBack();
	return (
		<button
			aria-label={t("back")}
			className={styles.icon}
			data-pim-back=""
			onClick={back}
			type="button"
		>
			<ChevronLeftIcon />
		</button>
	);
}

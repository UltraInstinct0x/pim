// Alerts on this phone: asking the system, telling the server where to send them, and what a tap on one opens.

import { navigate } from "@earendil-works/pi-roam/v1/web";
import { useCallback, useEffect, useState } from "react";
import { iosPlugin } from "../plugin.ts";
import { usePimAction } from "./pim.ts";

const SCOPE = iosPlugin.route("phone");
const WORKER = iosPlugin.route("phone-worker.js");

/** `none`: this browser has no alerts here (on an iPhone: Pim isn't opened from the home screen). */
type State = "none" | "off" | "on" | "blocked";

export function useAlerts() {
	const { run, ready, error } = usePimAction();
	const [state, setState] = useState<State>("none");
	const [failure, setFailure] = useState<string>();
	const [busy, setBusy] = useState(false);
	const look = useCallback(async () => {
		if (!("serviceWorker" in navigator) || !("PushManager" in window) || !("Notification" in window)) return setState("none");
		if (Notification.permission === "denied") return setState("blocked");
		const worker = await navigator.serviceWorker.getRegistration(SCOPE);
		setState((await worker?.pushManager.getSubscription()) ? "on" : "off");
	}, []);
	useEffect(() => void look(), [look]);
	const turn = async (on: boolean) => {
		if (!ready || busy) return;
		setBusy(true);
		setFailure(undefined);
		try {
			// Asked first, in the tap itself: the system refuses the question later.
			if (on && (await Notification.requestPermission()) !== "granted") return;
			const worker = await navigator.serviceWorker.register(WORKER, { scope: SCOPE });
			const old = await worker.pushManager.getSubscription();
			if (!on) {
				if (old !== null) {
					await run((pim, ctx) => pim.alertsOff({ endpoint: old.endpoint }, ctx));
					await old.unsubscribe();
				}
				return;
			}
			const key = await run((pim, ctx) => pim.alertsKey(ctx));
			if (key.kind !== "done") return;
			await active(worker);
			await old?.unsubscribe();
			const made = await worker.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key.value });
			const { p256dh = "", auth = "" } = made.toJSON().keys ?? {};
			const told = await run((pim, ctx) => pim.alertsOn({ endpoint: made.endpoint, p256dh, auth }, ctx));
			if (told.kind !== "done") await made.unsubscribe();
		} catch (error) {
			setFailure(error instanceof Error ? error.message : String(error));
		} finally {
			setBusy(false);
			void look();
		}
	};
	return { state, turn, busy, error: error ?? failure };
}

/** Waits for a new worker to be at work: only then the browser subscribes. */
async function active(worker: ServiceWorkerRegistration): Promise<void> {
	const starting = worker.installing ?? worker.waiting;
	if (worker.active !== null || starting === null) return;
	await new Promise<void>((done) => starting.addEventListener("statechange", () => starting.state === "activated" && done()));
}

/** Opens what a tapped alert names, and shows on Pim's icon how much waits. */
export function useAlertTaps(waiting: number): void {
	useEffect(() => {
		if (!("serviceWorker" in navigator)) return;
		const tapped = ({ data }: MessageEvent) => {
			if (data?.pim !== "open" || typeof data.open !== "string") return;
			const open = data.open;
			// A path on this Pi only: never a protocol-relative address (`//host`), a backslash reading as one, or a control
			// character the browser's URL parser drops to make one.
			if (
				open.startsWith("/") &&
				!open.startsWith("//") &&
				!open.startsWith("/\\") &&
				!/[\x00-\x1f\x7f]/.test(open) &&
				new URL(open, location.origin).origin === location.origin
			)
				navigate(open);
		};
		navigator.serviceWorker.addEventListener("message", tapped);
		navigator.serviceWorker.startMessages();
		return () => navigator.serviceWorker.removeEventListener("message", tapped);
	}, []);
	useEffect(() => {
		// Refused where Pim isn't an app on the home screen: then there is no icon either.
		void navigator.setAppBadge?.(waiting).catch(() => undefined);
	}, [waiting]);
}

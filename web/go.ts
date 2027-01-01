// Moves between Pim's screens, and their links.

import { homePath } from "@earendil-works/pi-roam/v1/web";
import { createContext, useContext, useMemo } from "react";
import { PimApp } from "../contract.ts";
import { type PimRoute, pimRoute } from "./route.ts";

/** How Pim's frame moves: a history step, or in place. */
export const GoContext = createContext<{ go: (to: PimRoute) => void; replace: (to: PimRoute) => void } | undefined>(undefined);

export function useGo() {
	const moves = useContext(GoContext);
	return useMemo(
		() => ({
			href: (to: PimRoute) => homePath(pimRoute.format(to), PimApp),
			open: (to: PimRoute) => moves?.go(to),
			replace: (to: PimRoute) => moves?.replace(to),
		}),
		[moves],
	);
}

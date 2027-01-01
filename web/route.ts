// Pim's piece of the address: which of its screens shows. Every screen has one, so Back, a reload and a shared link work.

import type { SessionId, ThingId, WorkspaceId } from "@earendil-works/pi-roam/v1";
import type { RouteShape } from "@earendil-works/pi-roam/v1/web";

export type PimRoute =
	| { readonly kind: "home" }
	| { readonly kind: "goals" }
	| { readonly kind: "all" }
	| { readonly kind: "archived" }
	/** `""`: the sessions in no space. */
	| { readonly kind: "space"; readonly space: WorkspaceId | "" }
	| { readonly kind: "session"; readonly session: SessionId }
	| { readonly kind: "goal" | "document"; readonly workspace: WorkspaceId; readonly document: ThingId };

export const HOME: PimRoute = { kind: "home" };

export const pimRoute: RouteShape<PimRoute> = {
	// The address is a trust boundary; the ids in it are opaque, and Pi decides who may read what they name.
	parse: ([kind, id, more, ...inner]) => {
		if (kind === undefined) return { value: HOME, inner: [] };
		if ((kind === "goals" || kind === "all" || kind === "archived") && id === undefined) return { value: { kind }, inner: [] };
		if (kind === "unsorted" && id === undefined) return { value: { kind: "space", space: "" }, inner: [] };
		if (!id) return undefined;
		if (kind === "space" && more === undefined) return { value: { kind, space: id as WorkspaceId }, inner: [] };
		if (kind === "session" && more === undefined) return { value: { kind, session: id as SessionId }, inner: [] };
		if ((kind === "goal" || kind === "document") && more)
			return { value: { kind, workspace: id as WorkspaceId, document: more as ThingId }, inner };
		return undefined;
	},
	format: (value) => {
		switch (value.kind) {
			case "home":
				return [];
			case "space":
				return value.space === "" ? ["unsorted"] : ["space", value.space];
			case "session":
				return ["session", value.session];
			case "goal":
			case "document":
				return [value.kind, value.workspace, value.document];
			default:
				return [value.kind];
		}
	},
};

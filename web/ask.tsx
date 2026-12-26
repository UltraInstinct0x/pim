// The message box at the foot of Home and of a space: Pi's own composer (files, mentions, drafts), writing to the
// person's chief or starting a session in the space picked.

import { type Context, type SessionId, sessionOf, type WorkspaceId } from "@earendil-works/pi-roam/v1";
import type { ModelChoice } from "@earendil-works/pi-roam/v1/harness";
import { SessionWorkspace } from "@earendil-works/pi-roam/v1/sessions";
import {
	ChoiceRow,
	EditSquareIcon,
	FolderIcon,
	plugin,
	RowList,
	RowSheet,
	useMessages,
	usePageSlot,
	useWorkspace,
} from "@earendil-works/pi-roam/v1/web";
import { firstOffered, ModelPicker, useSessionModels } from "@earendil-works/pi-roam/v1/web/providers";
import { useNearestDefaults } from "@earendil-works/pi-roam/v1/web/sessions";
import { Composer, type HandOver, type SendHow } from "@earendil-works/pi-roam/v1/web/transcript";
import { useMemo, useState } from "react";
import { messages } from "../messages.ts";
import { useGo } from "./go.ts";
import { Glyph, PimMark } from "./marks.tsx";
import styles from "./pim.module.css";
import { usePim, usePimAction } from "./pim.ts";
import { useTree } from "./tree.ts";

/** The chief as a place to write to; a space is its id, no space `""`. */
const CHIEF = "chief";

/** Where the last message from Home went. */
const LastTo = plugin("khosla.ios").pageSlot<string | null>("ask-to", {
	initial: null,
	stored: { version: 1, parse: (value) => (typeof value === "string" ? value : undefined) },
});

const NO_READ = [] as const;

/** What plugins add to a composer, but for the chips below it: a phone has no room for them. */
const SLOTS = ["controls", "footer", "suggestions", "attach"] as const;

/** `space`: the one whose screen it is on; none: Home's, where the person picks. */
export function Ask({ space }: { readonly space?: WorkspaceId | "" }) {
	const { pi, spaces } = useTree();
	const { chief } = usePim();
	const [last, setLast] = usePageSlot(LastTo);
	const known = last === "" || (last === CHIEF ? chief != null : spaces.some(({ id }) => id === last));
	const to = space ?? (known && last !== null ? last : chief != null ? CHIEF : "");
	if (pi === null) return <div className={styles.dock} data-waiting="" />;
	return (
		<AskAt
			chief={to === CHIEF ? (chief ?? null) : null}
			key={to}
			onTo={space === undefined ? setLast : undefined}
			place={to === "" || to === CHIEF ? pi : (to as WorkspaceId)}
			to={to}
		/>
	);
}

function AskAt({
	place,
	to,
	chief,
	onTo,
}: {
	readonly place: WorkspaceId;
	readonly to: string;
	readonly chief: SessionId | null;
	readonly onTo: ((to: string) => void) | undefined;
}) {
	const { t } = useMessages(messages);
	const { open } = useGo();
	const { spaces } = useTree();
	const held = useWorkspace(place, NO_READ);
	const make = held.kind === "ready" ? held.held.can.make : undefined;
	const offered = useSessionModels(place, "new");
	const models = offered.kind === "ready" ? offered.rows : undefined;
	const nearest = useNearestDefaults(place);
	const defaults = nearest.kind === "ready" ? nearest.defaults : undefined;
	const [picked, setPicked] = useState<ModelChoice>();
	const { run } = usePimAction();
	const model = picked ?? defaults?.model ?? firstOffered(models);
	const name = spaces.find(({ id }) => id === to)?.name;
	const send = async (_parts: unknown, _how: SendHow, ctx: Context, handOver?: HandOver) => {
		if (chief !== null) {
			handOver?.(chief);
			open({ kind: "session", session: chief });
			return;
		}
		if (make === undefined) throw new Error(t(held.kind === "loading" ? "loading" : "cantStart"));
		if (model == null) throw new Error(t(models === undefined ? "loading" : "noModel"));
		const { workspace } = await make.makeWorkspace(
			{
				kind: SessionWorkspace.name,
				name: t("newSession"),
				// Private where the space's defaults say so; its first message names it.
				input: { model, ...(defaults?.shared === false ? { shared: false } : {}), nameFromFirstMessage: true },
			},
			ctx,
		);
		const session = sessionOf(workspace);
		// Left before it answers, its answer still counts as new.
		void run((pim, on) => pim.seen({ session }, on));
		handOver?.(session);
		open({ kind: "session", session });
	};
	const where = useMemo(() => ({ workspace: place }), [place]);
	const footer = useMemo(
		() => (
			<span className={styles.where}>
				{onTo === undefined ? null : <To onTo={onTo} to={to} />}
				{chief === null ? (
					<ModelPicker addProvidersAt={place} models={models} onChange={setPicked} value={model ?? null} variant="ghost" />
				) : null}
			</span>
		),
		[to, onTo, chief, place, models, model],
	);
	return (
		<div className={styles.dock} data-pim-ask={to}>
			<Composer
				draft={`pim/${to}`}
				footer={footer}
				placeholder={chief !== null ? t("askChief") : name === undefined ? t("askPi") : t("askIn", name)}
				send={send}
				slots={SLOTS}
				where={where}
			/>
		</div>
	);
}

/** Who gets the message: a small button showing it, and the choices. */
function To({ to, onTo }: { readonly to: string; readonly onTo: (to: string) => void }) {
	const { t } = useMessages(messages);
	const { spaces } = useTree();
	const { chief } = usePim();
	const [open, setOpen] = useState(false);
	const name = to === CHIEF ? t("chief") : to === "" ? t("noSpace") : (spaces.find(({ id }) => id === to)?.name ?? "");
	return (
		<>
			<button aria-label={`${t("sendTo")}: ${name}`} className={styles.to} onClick={() => setOpen(true)} type="button">
				{to === CHIEF ? <PimMark size={18} /> : to === "" ? <FolderIcon /> : <Glyph seed={to} size={18} />}
			</button>
			{open ? (
				<RowSheet Icon={EditSquareIcon} line={name} onClose={() => setOpen(false)} title={t("sendTo")}>
					{({ close }) => {
						const pick = (id: string) => () => {
							onTo(id);
							close();
						};
						return (
							<RowList>
								{chief == null ? null : (
									<ChoiceRow Icon={ChiefIcon} current={to === CHIEF} description={t("chiefLine")} name={t("chief")} onChoose={pick(CHIEF)} />
								)}
								<ChoiceRow Icon={EditSquareIcon} current={to === ""} description={t("noSpace")} name={t("newSession")} onChoose={pick("")} />
								{spaces.map((space) => (
									<ChoiceRow Icon={FolderIcon} current={to === space.id} key={space.id} name={space.name} onChoose={pick(space.id)} />
								))}
							</RowList>
						);
					}}
				</RowSheet>
			) : null}
		</>
	);
}

function ChiefIcon() {
	return <PimMark size={20} />;
}

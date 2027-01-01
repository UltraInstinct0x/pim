// The small pictures: a mark of its own for each space and session, and Pim's own m.

import { memo } from "react";
import styles from "./pim.module.css";

const PALETTE = ["#e48a7a", "#91ccd1", "#4f8eb3", "#eab65d"];

/** A 5 × 5 pixel mark made from an id: the same thing looks the same everywhere, and unlike its neighbours. */
export const Glyph = memo(function Glyph({ seed, size = 28 }: { readonly seed: string; readonly size?: number }) {
	return <Pixels cells={cellsOf(seed)} size={size} gap={0.04} />;
});

/** Pim's mark: an m of blocks. */
export function PimMark({ size = 44 }: { readonly size?: number }) {
	const [g, p, o, _] = ["#48a384", "#8668b8", "#ff8a3d", undefined];
	return <Pixels cells={[g, g, _, p, _, g, _, g, _, p, g, _, g, _, p, g, _, g, _, o]} size={size} gap={0} />;
}

function Pixels({ cells, size, gap }: { readonly cells: readonly (string | undefined)[]; readonly size: number; readonly gap: number }) {
	const rows = cells.length / 5;
	return (
		<svg aria-hidden className={styles.pixels} width={size} height={(size * rows) / 5} viewBox={`0 0 5 ${rows}`} shapeRendering="crispEdges">
			{cells.map((fill, index) =>
				fill === undefined ? null : (
					// biome-ignore lint/suspicious/noArrayIndexKey: a cell is its place.
					<rect key={index} x={(index % 5) + gap} y={Math.floor(index / 5) + gap} width={1 - 2 * gap} height={1 - 2 * gap} fill={fill} />
				),
			)}
		</svg>
	);
}

/** Mirrored left to right, in a main colour with a second one for accents; as the iPhone app draws them. */
function cellsOf(seed: string): (string | undefined)[] {
	let bits = 0xcbf29ce484222325n;
	for (const byte of new TextEncoder().encode(seed)) bits = BigInt.asUintN(64, (bits ^ BigInt(byte)) * 0x100000001b3n);
	bits ^= bits >> 31n;
	const at = (shift: number, mask: bigint) => Number((bits >> BigInt(shift)) & mask);
	const main = Number(bits % 4n);
	const accent = (main + 1 + Number((bits >> 8n) % 3n)) % 4;
	const cells: (string | undefined)[] = Array(25).fill(undefined);
	for (let index = 0; index < 15; index++) {
		const [row, column] = [Math.floor(index / 3), index % 3];
		const roll = at(16 + index * 3, 7n);
		const color = roll < 3 ? undefined : PALETTE[roll === 7 ? accent : main];
		cells[row * 5 + column] = color;
		cells[row * 5 + 4 - column] = color;
	}
	// The spine is always there, so no mark comes out nearly empty.
	for (const row of [1, 2, 3]) cells[row * 5 + 2] ??= PALETTE[main];
	return cells;
}

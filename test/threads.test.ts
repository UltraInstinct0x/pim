// A failed thread's reason in words: Durable's codes mapped as Pi Roam's page does, never its raw detail (which may
// quote the transcript), and a plain fallback for a code this plugin doesn't know.

import assert from "node:assert/strict";
import { it } from "node:test";
import { failedReasonOf } from "../board.ts";

it("writes a failed run's reason in words and never sends its raw detail", () => {
	assert.equal(failedReasonOf({ kind: "failed", reason: "model_error", detail: "quoted transcript" }), "The model's answer failed");
	assert.equal(failedReasonOf({ kind: "failed", reason: "turn_limit", detail: "3 turns" }), "Reached its turn limit");
	assert.equal(failedReasonOf({ kind: "failed", reason: "no_model" }), "No model available");
	assert.equal(failedReasonOf({ kind: "failed", reason: "a_reason_from_a_later_pi" }), "Ended without an answer");
	assert.equal(failedReasonOf({ kind: "stopped" }), undefined);
	assert.equal(failedReasonOf({ kind: "busy" }), undefined);
	assert.equal(failedReasonOf({ kind: "idle" }), undefined);
});

import { describe, it, expect } from "vitest";
import { readFileSync } from "fs";
import { resolve } from "path";

/**
 * Wiring tests for MessageInterface.sendReaction negative-reaction dispatch
 * (bluebubbles-server#70).
 *
 * sendReaction depends on the live Server() singleton (messageManager,
 * MessagePromise resolution against chat.db, privateApi, iMessageRepo), which
 * the repo does not stand up in unit tests — there is no behavioral harness for
 * the interface. Following the source-inspection convention already used by
 * chatRouter.test.ts, these tests pin the dispatch *wiring* so a regression that
 * reintroduces the old "throw on negative" behavior, or drops the tapback-remove
 * dispatch, fails here. The end-to-end removal itself is UI-bound (ax-helper
 * drives a live Messages.app context menu) and is covered by the ax-helper
 * package + manual verification, not headless CI.
 */
describe("MessageInterface.sendReaction negative dispatch (#70)", () => {
    const source = readFileSync(resolve(__dirname, "../messageInterface.ts"), "utf-8");

    it("imports the negative → ax-helper mapping", () => {
        expect(source).toContain("negativeReactionToAxHelperType");
    });

    it("no longer throws the pre-#70 'not supported on Tahoe' error for negatives", () => {
        // The old option-A behavior explicitly threw for negative reactions on
        // Tahoe. #70 replaces that with a tapback-remove dispatch.
        expect(source).not.toContain("Removing tapbacks is not supported");
    });

    it("dispatches negative reactions to axService.tapbackRemove", () => {
        expect(source).toMatch(/axService\.tapbackRemove\(/);
    });

    it("still dispatches positive reactions to axService.tapback", () => {
        expect(source).toMatch(/axService\.tapback\(/);
    });

    it("gates the remove dispatch behind the isNegative branch on the ax-helper path", () => {
        // Ensure the tapbackRemove call is reached via the negative branch, not
        // unconditionally — the positive tapback path must remain intact.
        const match = source.match(/if \(isNegative\)[\s\S]*?axService\.tapbackRemove\(/);
        expect(match).not.toBeNull();
    });
});

import { describe, it, expect } from "vitest";
import { readFileSync } from "fs";
import { resolve } from "path";

/**
 * Capability-gating tests for the Private API call sites in ActionHandler
 * (bluebubbles-server#73).
 *
 * ActionHandler transitively imports the AppleScript layer, MessageInterface,
 * FileSystem and the Server singleton, so it is not stood up in unit tests
 * (the repo has no behavioral harness for it). Following the source-inspection
 * convention used by chatRouter.test.ts, these tests pin the *gating* wiring:
 * the outbound typing / mark-read call sites must consult the non-throwing
 * capability check rather than the bare `enable_private_api` config flag, so a
 * disconnected helper (TCC-invalidated per openclaw-infra#1053) no longer leads
 * to a blindly-attempted PA call and a logged failure per request.
 */
describe("ActionHandler Private API capability gating (#73)", () => {
    const src = readFileSync(resolve(__dirname, "../actions.ts"), "utf-8");

    it("imports the non-throwing isPrivateApiAvailable capability check", () => {
        expect(src).toContain("isPrivateApiAvailable");
    });

    for (const method of ["startOrStopTypingInChat", "markChatRead", "updateTypingStatus"]) {
        it(`${method} gates on isPrivateApiAvailable() and drops the config-only guard`, () => {
            const match = src.match(new RegExp(`static ${method} = async[\\s\\S]*?\\n    };`));
            expect(match, `${method} not found`).not.toBeNull();
            const body = match![0];
            // Gates on the capability check…
            expect(body, `${method} should call isPrivateApiAvailable()`).toContain("isPrivateApiAvailable()");
            // …and no longer on the raw config flag alone (which let a
            // disconnected-helper state fall through to a blind PA attempt).
            expect(body, `${method} should not read enable_private_api directly`).not.toContain(
                'getConfig("enable_private_api")'
            );
        });
    }
});

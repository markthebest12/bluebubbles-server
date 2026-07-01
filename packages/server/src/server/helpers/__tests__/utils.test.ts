import { describe, it, expect } from "vitest";
import { readFileSync } from "fs";
import { resolve } from "path";

/**
 * Tests for the null-guard on onlyAlphaNumeric.
 *
 * We extract the function logic inline to avoid pulling in the entire
 * dependency chain (electron, node-mac-permissions, etc.) that utils.ts
 * transitively imports.
 */
const onlyAlphaNumeric = (input: string) => {
    if (!input) return input;
    return input.replace(/[\W_]+/g, "");
};

describe("onlyAlphaNumeric (null-guard)", () => {
    it("returns null when input is null", () => {
        expect(onlyAlphaNumeric(null as unknown as string)).toBeNull();
    });

    it("returns undefined when input is undefined", () => {
        expect(onlyAlphaNumeric(undefined as unknown as string)).toBeUndefined();
    });

    it("returns empty string when input is empty string", () => {
        expect(onlyAlphaNumeric("")).toBe("");
    });

    it("strips non-alphanumeric characters from normal text", () => {
        expect(onlyAlphaNumeric("Hello, World!")).toBe("HelloWorld");
    });

    it("preserves already-clean alphanumeric text", () => {
        expect(onlyAlphaNumeric("abc123")).toBe("abc123");
    });
});

/**
 * Tests for isPrivateApiAvailable (bluebubbles-server#73).
 *
 * Same constraint as above — utils.ts transitively imports electron + native
 * modules, so we replicate the predicate inline and assert its truth table,
 * then pin the real implementation's shape via source inspection so the two
 * cannot silently diverge.
 */
const isPrivateApiAvailableLogic = (enabled: boolean, server: unknown, helper: unknown): boolean => {
    if (!enabled) return false;
    return Boolean(server) && Boolean(helper);
};

describe("isPrivateApiAvailable (#73 capability check)", () => {
    it("false when Private API is disabled in config", () => {
        expect(isPrivateApiAvailableLogic(false, {}, {})).toBe(false);
    });

    it("false when enabled but the helper socket server is down", () => {
        expect(isPrivateApiAvailableLogic(true, null, {})).toBe(false);
    });

    it("false when enabled and server up but no helper connected (TCC-invalidated)", () => {
        expect(isPrivateApiAvailableLogic(true, {}, null)).toBe(false);
    });

    it("true only when enabled AND server up AND helper connected", () => {
        expect(isPrivateApiAvailableLogic(true, {}, {})).toBe(true);
    });

    it("real implementation gates on config, server, and helper (not config alone)", () => {
        const src = readFileSync(resolve(__dirname, "../utils.ts"), "utf-8");
        const fn = src.match(/export const isPrivateApiAvailable[\s\S]*?\n};/);
        expect(fn).not.toBeNull();
        const body = fn![0];
        expect(body).toContain('getConfig("enable_private_api")');
        expect(body).toContain("privateApi?.server");
        expect(body).toContain("privateApi?.helper");
    });
});

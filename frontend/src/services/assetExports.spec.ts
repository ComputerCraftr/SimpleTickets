import { describe, it, expect } from "vitest";
import { currencyScale } from "./inventory";
describe("inventory amounts and exports", () => {
    it("keeps currency minor units distinct", () => {
        expect(["USD", "JPY", "KWD"].map(currencyScale)).toEqual([100, 1, 1000]);
    });
});

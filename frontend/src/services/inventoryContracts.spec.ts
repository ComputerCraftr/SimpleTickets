import { describe, expect, it } from "vitest";
import {
    assetPage,
    historySchema,
    optionsSchema,
    reportPage,
    bulkResult,
} from "./inventoryContracts";

describe("inventory response contracts", () => {
    it("checks option lists and page sizes before rendering", () => {
        const data = {
            companies: [{ id: 1, name: "HQ", currency: null }],
            sites: [],
            categories: [],
            users: [],
        };
        expect(optionsSchema.parse(data)).toEqual(data);
        expect(
            optionsSchema.safeParse({
                ...data,
                sites: [{ company: 1, name: "Office", id: 1, actions: [1] }],
            }).success,
        ).toBe(false);
        const asset = {
            id: 1,
            tag: "T",
            name: "Desk",
            company: 1,
            companyName: "HQ",
            site: 2,
            siteName: "Office",
            user: null,
            holder: null,
            category: 1,
            pending: true,
            destination: null,
            actions: ["view"],
        };
        expect(assetPage.parse({ total: 1, items: [asset] }).items[0]).toEqual(asset);
        expect(
            assetPage.safeParse({ total: 51, items: Array.from({ length: 51 }, () => asset) })
                .success,
        ).toBe(false);
        expect(assetPage.safeParse({ total: 1, items: [{ ...asset, site: null }] }).success).toBe(
            false,
        );
    });
    it("rejects malformed financial changes and invalid dates", () => {
        expect(
            historySchema.safeParse({
                items: [],
                months: [{ date: "2025-02-29", original: null, updated: 0 }],
            }).success,
        ).toBe(false);
        expect(
            bulkResult.safeParse({ preview: [{ id: 1, before: 0, after: 0, skip: false }] })
                .success,
        ).toBe(false);
    });
    it("distinguishes group totals from details and checks every amount", () => {
        const figures = {
            cost: 100,
            opening: null,
            period: 1,
            accumulated: 1,
            closing: 99,
            residual: 0,
            adjustments: 0,
        };
        const group = {
            company: 1,
            groupName: "HQ",
            currency: "USD",
            count: 1,
            pending: 0,
            originalPending: 0,
            difference: 0,
            original: figures,
            updated: figures,
        };
        const data = { items: [group], total: 1, snapshot: "s" };
        const summary = reportPage("company", false);
        expect(summary.parse(data)).toEqual(data);
        expect(reportPage("company", true).safeParse(data).success).toBe(false);
        expect(reportPage("site", false).safeParse(data).success).toBe(false);
        for (const invalid of [
            { currency: "?" },
            { updated: { ...figures, closing: 1.5 } },
            { original: null },
            { pending: true },
        ])
            expect(summary.safeParse({ ...data, items: [{ ...group, ...invalid }] }).success).toBe(
                false,
            );
    });
});

import { mount, flushPromises } from "@vue/test-utils";
import { describe, it, expect, vi, beforeEach } from "vitest";
import { axe } from "vitest-axe";
import Report from "./DepreciationReport.vue";

const api = vi.hoisted(() => vi.fn<(url: string, init?: RequestInit) => Promise<unknown>>());
vi.mock("../services/api", () => ({ requestJson: api }));
vi.mock("../services/inventory", async (importOriginal) => ({
    ...(await importOriginal<typeof import("../services/inventory")>()),
    today: () => "2025-01-31",
    currencyScale: () => 100,
    money: (n: number | null, c: string) => (n == null ? "—" : c + " " + (n / 100).toFixed(2)),
}));
const figures = {
    cost: 365000,
    opening: 365000,
    period: 31000,
    accumulated: 31000,
    adjustments: 0,
    closing: 334000,
    residual: 0,
};
const row = {
    id: 1,
    tag: "T1",
    name: "Laptop",
    company: 1,
    site: 1,
    category: 1,
    user: 0,
    currency: "USD",
    original: figures,
    updated: { ...figures, closing: 300600, adjustments: 36500, period: 27900 },
    difference: -33400,
    late: ["2025-02-02"],
    pending: false,
    originalPending: false,
    history: true,
    start: "2025-01-01",
    end: "2025-01-31",
};
const options = {
    companies: [{ id: 1, name: "Acme", currency: "USD" }],
    sites: [{ id: 1, name: "HQ", company: 1, actions: [] }],
    categories: [{ id: 1, name: "Laptop", company: 1 }],
    users: [],
};

describe("depreciation reporting", () => {
    beforeEach(() => {
        api.mockReset();
        api.mockResolvedValue({
            snapshot: "123",
            total: 2,
            items: [
                { ...row, groupName: "Acme" },
                { ...row, id: 2, tag: "T2", currency: "EUR", groupName: "Acme" },
            ],
        });
    });
    it("renders separate currency totals and drills into late adjustments", async () => {
        const main = document.createElement("main");
        document.body.append(main);
        const wrapper = mount(Report, { attachTo: main, props: { options, canExport: true } });
        await wrapper.find("form").trigger("submit");
        await flushPromises();
        expect(await axe(main)).toHaveNoViolations();
        expect(wrapper.text()).toContain("USD 3340.00");
        expect(wrapper.text()).toContain("EUR 3340.00");
        api.mockResolvedValueOnce({ snapshot: "123", total: 1, items: [row] });
        await wrapper
            .findAll("button")
            .find((b) => b.text().includes("Acme · USD"))!
            .trigger("click");
        await flushPromises();
        expect(api.mock.calls.at(-1)![0]).toContain("detail=1&currency=USD&page=0");
        expect(wrapper.text()).toContain("Late entries · 2025-02-02");
        expect(await axe(main)).toHaveNoViolations();
        await wrapper
            .findAll("button")
            .find((b) => b.text().includes("#1 T1"))!
            .trigger("click");
        expect(wrapper.emitted("open")?.[0]).toEqual([1]);
        wrapper.unmount();
        main.remove();
    });
    it("requests the selected as-of date", async () => {
        const wrapper = mount(Report, { props: { options, canExport: false } });
        await wrapper.find("select").setValue("As of");
        await wrapper.find("input[type=date]:not([disabled])").setValue("2025-01-15");
        await wrapper.find("form").trigger("submit");
        await flushPromises();
        expect(api).toHaveBeenCalledWith(
            "/api/reports/depreciation?start=2025-01-15&end=2025-01-15&group=company&page=0",
            expect.anything() as unknown,
            expect.anything() as unknown,
        );
    });
    it("bounds rendered rows and discards a stale response", async () => {
        let resolveOld!: (value: unknown) => void;
        api.mockImplementationOnce(
            () =>
                new Promise((resolve) => {
                    resolveOld = resolve;
                }),
        );
        const wrapper = mount(Report, { props: { options, canExport: true } });
        await wrapper.find("form").trigger("submit");
        await wrapper.find("input[type=search]").setValue("new");
        api.mockResolvedValueOnce({
            snapshot: "456",
            total: 10000,
            items: Array.from({ length: 20 }, (_, i) => ({ ...row, id: i + 1, groupName: "New" })),
        });
        await wrapper.find("form").trigger("submit");
        await flushPromises();
        resolveOld({ snapshot: "old", total: 1, items: [{ ...row, groupName: "Old" }] });
        await flushPromises();
        expect(wrapper.text()).not.toContain("Old");
        expect(wrapper.findAll("tbody tr")).toHaveLength(60);
        expect(wrapper.text()).toContain("10000 groups");
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "Next")!
            .trigger("click");
        expect(api.mock.calls.at(-1)![0]).toContain("snapshot=456&page=1");
    });

    it("aborts an outstanding request when the report unmounts", async () => {
        api.mockImplementationOnce(() => new Promise(() => {}));
        const wrapper = mount(Report, { props: { options, canExport: true } });
        await wrapper.find("form").trigger("submit");
        const signal = api.mock.calls[0]?.[1]?.signal;
        expect(signal?.aborted).toBe(false);
        wrapper.unmount();
        expect(signal?.aborted).toBe(true);
    });
});

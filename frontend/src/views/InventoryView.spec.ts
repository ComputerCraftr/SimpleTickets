import { flushPromises, mount } from "@vue/test-utils";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { axe } from "vitest-axe";
import { useAuth } from "../composables/useAuth";
import InventoryView from "./InventoryView.vue";

const api = vi.hoisted(() => vi.fn<(url: string) => Promise<unknown>>());
const loadAssets = vi.hoisted(() => vi.fn<() => Promise<unknown>>());
vi.mock("../services/api", () => ({ requestJson: api }));
vi.mock("../services/inventory", async (original) => ({
    ...(await original<typeof import("../services/inventory")>()),
    assets: loadAssets,
}));

describe("inventory accessibility", () => {
    beforeEach(() => {
        useAuth().session.value = {
            authenticated: true,
            permissions: ["inventory.register", "inventory.assign", "inventory.report"],
        };
        api.mockReset();
        api.mockResolvedValue({
            companies: [{ id: 1, name: "Acme", currency: "USD" }],
            sites: [{ id: 1, name: "HQ", company: 1, actions: ["register"] }],
            categories: [{ id: 1, name: "Laptop", company: 1 }],
            users: [],
        });
        loadAssets.mockReset();
        loadAssets.mockResolvedValue({
            total: 51,
            items: [
                {
                    id: 1,
                    tag: "T1",
                    name: "Laptop",
                    companyName: "Acme",
                    siteName: "HQ",
                    actions: [],
                },
            ],
        });
    });
    it("audits the populated inventory, pagination and registration form", async () => {
        const wrapper = mount(InventoryView, { attachTo: document.body });
        await flushPromises();
        expect(wrapper.text()).toContain("T1");
        expect(wrapper.text()).toContain("Next");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "Add asset")!
            .trigger("click");
        await flushPromises();
        expect(wrapper.find("input[required]").exists()).toBe(true);
        expect(loadAssets).toHaveBeenCalledTimes(1);
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        wrapper.unmount();
    });
    it("loads the asset list only when returning from Reports", async () => {
        const wrapper = mount(InventoryView);
        await flushPromises();
        for (const [tab, calls] of [
            ["Reports", 1],
            ["Register", 2],
        ] as const) {
            await wrapper
                .findAll("button")
                .find((b) => b.text() === tab)!
                .trigger("click");
            await flushPromises();
            expect(loadAssets).toHaveBeenCalledTimes(calls);
        }
        wrapper.unmount();
    });
    it("audits a visible load error", async () => {
        loadAssets.mockRejectedValueOnce(new Error("Unable to load assets"));
        const wrapper = mount(InventoryView, { attachTo: document.body });
        await flushPromises();
        expect(wrapper.get('[role="alert"]').text()).toContain("Unable to load assets");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        wrapper.unmount();
    });
});

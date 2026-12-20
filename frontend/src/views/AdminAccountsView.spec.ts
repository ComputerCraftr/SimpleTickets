import { describe, expect, it, vi } from "vitest";
import { ref } from "vue";
import { mount, flushPromises } from "@vue/test-utils";
import { axe } from "vitest-axe";
import AdminAccountsView from "./AdminAccountsView.vue";

const requestJson = vi.hoisted(() => vi.fn());
vi.mock("../services/api", () => ({ requestJson }));
vi.mock("../composables/useAuth", () => ({
    useAuth: () => ({
        session: ref({ permissions: ["accounts.manage", "sites.manage"] }),
        refresh: vi.fn(),
    }),
}));
vi.mock("vue-router", () => ({ useRouter: () => ({ push: vi.fn() }) }));

describe("AdminAccountsView", () => {
    it("loads administration data and exposes accessible forms", async () => {
        requestJson.mockImplementation((url: string) =>
            Promise.resolve(
                url === "/api/admin/roles" ? { roles: [], permissions: [] } : { items: [] },
            ),
        );
        const wrapper = mount(AdminAccountsView, { attachTo: document.body });
        await flushPromises();
        expect(requestJson).toHaveBeenCalledWith("/api/admin/users");
        for (const theme of ["light", "dark"]) {
            document.documentElement.setAttribute("data-theme", theme);
            document.documentElement.classList.toggle("dark", theme === "dark");
            for (const tab of wrapper.findAll('[role="tab"]')) {
                await tab.trigger("click");
                expect(tab.attributes("aria-selected")).toBe("true");
                expect(await axe(wrapper.element)).toHaveNoViolations();
            }
        }
        wrapper.unmount();
    });
    it("saves a role's selected permissions", async () => {
        requestJson.mockClear();
        requestJson.mockImplementation((url: string) =>
            Promise.resolve(
                url === "/api/admin/roles"
                    ? {
                          roles: [{ id: 1, name: "Agent", permissionCodes: [] }],
                          permissions: [{ code: "tickets.manage", name: "Manage tickets" }],
                      }
                    : { items: [] },
            ),
        );
        const wrapper = mount(AdminAccountsView);
        await flushPromises();
        await wrapper.get("#tab-roles").trigger("click");
        const checkbox = wrapper
            .findAll('input[type="checkbox"]')
            .find((item) => item.attributes("value") === "tickets.manage");
        expect(checkbox).toBeDefined();
        await checkbox!.setValue(true);
        const roleForm = wrapper
            .findAll("form")
            .find((form) => form.text().includes("Save Agent permissions"));
        await roleForm!.trigger("submit");
        await flushPromises();
        expect(requestJson).toHaveBeenCalledWith("/api/admin/roles/1/permissions", {
            method: "PATCH",
            body: JSON.stringify({ permissionCodes: ["tickets.manage"] }),
        });
    });
});

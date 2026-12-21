import { describe, expect, it, vi } from "vitest";
import { ref } from "vue";
import { mount, flushPromises } from "@vue/test-utils";
import { axe } from "vitest-axe";
import AdminAccountsView from "./AdminAccountsView.vue";

const requestJson = vi.hoisted(() =>
    vi.fn<(url: string, init?: RequestInit) => Promise<unknown>>(),
);
vi.mock("../services/api", () => ({ requestJson }));
vi.mock("../composables/useAuth", () => ({
    useAuth: () => ({
        session: ref({ permissions: ["accounts.manage", "sites.manage"] }),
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
        expect(requestJson.mock.calls.some(([url]) => url === "/api/admin/users")).toBe(true);
        const urls = requestJson.mock.calls.map(([url]) => url);
        expect(urls.filter((url) => url === "/api/companies")).toHaveLength(1);
        expect(urls.filter((url) => url.endsWith("/site-locations"))).toEqual([
            "/api/admin/site-locations",
        ]);
        for (const theme of ["light", "dark"]) {
            document.documentElement.setAttribute("data-theme", theme);
            document.documentElement.classList.toggle("dark", theme === "dark");
            for (const tab of wrapper.findAll('[role="tab"]')) {
                await tab.trigger("click");
                expect(tab.attributes("aria-selected")).toBe("true");
                expect(await axe(wrapper.element as Element)).toHaveNoViolations();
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
        expect(requestJson).toHaveBeenCalledWith(
            "/api/admin/roles/1/permissions",
            {
                method: "PATCH",
                body: JSON.stringify({ permissionCodes: ["tickets.manage"] }),
            },
            expect.anything(),
        );
    });
    it("filters role history with inclusive dates and discards stale account results", async () => {
        let finishFirst!: (value: unknown) => void;
        const first = new Promise<unknown>((resolve) => {
            finishFirst = resolve;
        });
        const user = (id: number, name: string) => ({
            id,
            name,
            firstName: name,
            lastName: "User",
            email: `${name}@example.test`,
            roleIds: [],
            companyId: null,
            phone: null,
            jobTitle: null,
            siteLocations: [],
            roleName: null,
            isActive: true,
        });
        requestJson.mockReset();
        requestJson.mockImplementation((url) => {
            if (url === "/api/admin/users")
                return Promise.resolve({ items: [user(1, "Ada"), user(2, "Bob")] });
            if (url === "/api/admin/roles") return Promise.resolve({ roles: [], permissions: [] });
            if (url.includes("/1/memberships")) return first;
            if (url.includes("/2/memberships"))
                return Promise.resolve({
                    items: [
                        {
                            role: "Agent",
                            grantedAt: "2025-01-01T12:00:00Z",
                            revokedAt: null,
                            imported: true,
                        },
                    ],
                    more: false,
                });
            return Promise.resolve({ items: [] });
        });
        const wrapper = mount(AdminAccountsView);
        await flushPromises();
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "Role history for Ada")!
            .trigger("click");
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "Role history for Bob")!
            .trigger("click");
        await flushPromises();
        finishFirst({
            items: [
                {
                    role: "Stale",
                    grantedAt: "2025-01-01T00:00:00Z",
                    revokedAt: null,
                    imported: false,
                },
            ],
            more: false,
        });
        await flushPromises();
        expect(wrapper.text()).toContain("Start before import unknown");
        expect(wrapper.text()).not.toContain("Stale");
        const inputs = wrapper
            .get('[aria-label="Role history for Bob"]')
            .findAll('input[type="date"]');
        await inputs[0]!.setValue("2025-01-01");
        await inputs[1]!.setValue("2025-01-01");
        await wrapper.get('[aria-label="Role history for Bob"] form').trigger("submit");
        await flushPromises();
        expect(
            requestJson.mock.calls.some(
                ([url]) =>
                    url === "/api/admin/users/2/memberships?page=0&start=2025-01-01&end=2025-01-01",
            ),
        ).toBe(true);
        wrapper.unmount();
    });
});

import { describe, expect, it, vi } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { axe } from "vitest-axe";
import SignupView from "./SignupView.vue";

const requestJson = vi.hoisted(() =>
    vi.fn<(url: string, init?: RequestInit) => Promise<unknown>>(),
);
const push = vi.hoisted(() => vi.fn());
vi.mock("../services/api", async (original) => ({
    ...(await original<typeof import("../services/api")>()),
    requestJson,
    fetchSites: vi
        .fn()
        .mockResolvedValue([{ id: 2, companyId: 1, companyName: "Acme", name: "Office" }]),
}));
vi.mock("vue-router", () => ({ useRouter: () => ({ push }) }));

describe("SignupView", () => {
    it("sends the selected site and passes accessibility checks in both themes", async () => {
        requestJson.mockResolvedValue({});
        const wrapper = mount(SignupView, { attachTo: document.body });
        await flushPromises();
        await wrapper.get('input[autocomplete="given-name"]').setValue("Ada");
        await wrapper.get('input[autocomplete="family-name"]').setValue("Smith");
        await wrapper.get('input[type="email"]').setValue("ada@example.com");
        await wrapper.get('input[type="password"]').setValue("longpassword");
        await wrapper.get("select").setValue("2");
        for (const theme of ["light", "dark"]) {
            document.documentElement.setAttribute("data-theme", theme);
            document.documentElement.classList.toggle("dark", theme === "dark");
            expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        }
        await wrapper.get("form").trigger("submit");
        await flushPromises();
        const signup = requestJson.mock.calls.find(([url]) => url === "/api/auth/signup");
        expect(JSON.parse(String(signup![1]?.body)) as unknown).toMatchObject({
            firstName: "Ada",
            siteLocationId: 2,
        });
        expect(push).toHaveBeenCalledWith("/tickets");
        wrapper.unmount();
    });
});

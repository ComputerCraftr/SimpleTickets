import { describe, expect, it, vi } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { axe } from "vitest-axe";
import LoginView from "./LoginView.vue";

const login = vi.hoisted(() => vi.fn());
const refresh = vi.hoisted(() => vi.fn());
const push = vi.hoisted(() => vi.fn());
vi.mock("../services/api", () => ({ login }));
vi.mock("../composables/useAuth", () => ({ useAuth: () => ({ refresh }) }));
vi.mock("vue-router", () => ({ useRouter: () => ({ push }) }));

describe("LoginView", () => {
    it("shows a failed login and leaves the user on the form", async () => {
        login.mockRejectedValueOnce(new Error("Invalid email or password."));
        const wrapper = mount(LoginView, {
            attachTo: document.body,
            global: { stubs: ["RouterLink"] },
        });
        await wrapper.get('input[type="email"]').setValue("user@example.com");
        await wrapper.get('input[type="password"]').setValue("bad-password");
        await wrapper.get("form").trigger("submit");
        await flushPromises();
        expect(wrapper.get('[role="alert"]').text()).toBe("Invalid email or password.");
        expect(push).not.toHaveBeenCalled();
        for (const dark of [false, true]) {
            document.documentElement.classList.toggle("dark", dark);
            expect(await axe(wrapper.element)).toHaveNoViolations();
        }
        wrapper.unmount();
    });
});

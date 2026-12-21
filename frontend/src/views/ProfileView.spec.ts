import { flushPromises, mount } from "@vue/test-utils";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { axe } from "vitest-axe";
import { useAuth } from "../composables/useAuth";
import ProfileView from "./ProfileView.vue";

const request = vi.hoisted(() => vi.fn<(url: string, init?: RequestInit) => Promise<unknown>>());
vi.mock("../services/api", () => ({ requestJson: request }));
describe("private profile avatar", () => {
    beforeEach(() => {
        useAuth().session.value = {
            authenticated: true,
            user: { name: "Ada", email: "ada@example.test" },
        };
        request.mockReset();
        request.mockResolvedValue({ preset: null, uploaded: false });
    });
    it("chooses a preset, removes it and exposes accessible controls", async () => {
        const wrapper = mount(ProfileView, { attachTo: document.body });
        await flushPromises();
        expect(wrapper.get('[aria-label="Current avatar"]').text()).toBe("A");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        request.mockResolvedValueOnce({ preset: "sun", uploaded: false });
        await wrapper
            .findAll("button")
            .find((b) => b.text().includes("Sun"))!
            .trigger("click");
        await flushPromises();
        expect(wrapper.find('[aria-pressed="true"]').text()).toContain("Sun");
        expect(request.mock.calls[1]![1]?.method).toBe("PATCH");
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "Remove avatar")!
            .trigger("click");
        await flushPromises();
        expect(wrapper.get('[aria-label="Current avatar"]').text()).toBe("A");
        wrapper.unmount();
    });
    it("clears an uploaded preview on image failure and account changes", async () => {
        request.mockResolvedValueOnce({ preset: null, uploaded: true });
        const wrapper = mount(ProfileView);
        await flushPromises();
        await wrapper.get("img").trigger("error");
        expect(wrapper.get('[aria-label="Current avatar"]').text()).toBe("A");
        useAuth().session.value = { authenticated: true, user: { id: 2, name: "Bob" } };
        await flushPromises();
        expect(wrapper.get('[aria-label="Current avatar"]').text()).toBe("B");
        expect(request).toHaveBeenCalledTimes(2);
        wrapper.unmount();
    });
    it("does not load avatar settings during impersonation", async () => {
        useAuth().session.value = { authenticated: true, impersonating: true };
        const wrapper = mount(ProfileView);
        await flushPromises();
        expect(request).not.toHaveBeenCalled();
        expect(wrapper.get('[role="alert"]').text()).toContain("impersonation");
        wrapper.unmount();
    });
});

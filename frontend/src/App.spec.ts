import { describe, it, expect, beforeEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { axe } from "vitest-axe";
import App from "./App.vue";

describe("App.vue", () => {
  beforeEach(() => {
    document.documentElement.classList.remove("dark");
    localStorage.clear();
  });

  it("renders accessible navigation landmarks, toggles theme, and passes WCAG axe audit", async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: "/", component: { template: "<h1>Home</h1>" } },
        { path: "/tickets", component: { template: "<h1>Tickets</h1>" } },
        { path: "/calendar", component: { template: "<h1>Calendar</h1>" } },
      ],
    });
    await router.push("/");
    await router.isReady();

    const wrapper = mount(App, {
      attachTo: document.body,
      global: { plugins: [router] },
    });
    await flushPromises();

    expect(await axe(wrapper.element)).toHaveNoViolations();

    const toggleBtn = wrapper.find('button[aria-pressed]');
    await toggleBtn.trigger("click");
    expect(document.documentElement.classList.contains("dark")).toBe(true);
    expect(await axe(wrapper.element)).toHaveNoViolations();

    wrapper.unmount();
  });
});

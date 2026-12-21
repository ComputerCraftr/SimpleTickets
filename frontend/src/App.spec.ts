import { describe, it, expect, beforeEach, vi } from "vitest";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { mount, flushPromises } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { axe } from "vitest-axe";
import { useAuth } from "./composables/useAuth";
import App from "./App.vue";

describe("App.vue", () => {
    beforeEach(() => {
        document.documentElement.classList.remove("dark");
        document.documentElement.removeAttribute("data-theme");
        document.documentElement.style.colorScheme = "";
        document.head.querySelectorAll('meta[name="darkreader-lock"]').forEach((el) => el.remove());
        localStorage.clear();
        useAuth().session.value = { authenticated: false };
    });

    it("renders accessible navigation landmarks, Dark Reader lock, theme toggle, and passes WCAG axe audit", async () => {
        const router = createRouter({
            history: createMemoryHistory(),
            routes: [
                { path: "/", component: { template: "<h1>Home</h1>" } },
                { path: "/tickets", component: { template: "<h1>Tickets</h1>" } },
                { path: "/admin", component: { template: "<div />" } },
                { path: "/login", component: { template: "<div />" } },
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

        expect(document.head.querySelector('meta[name="darkreader-lock"]')).not.toBeNull();
        expect(document.documentElement.getAttribute("data-theme")).toBe("light");
        expect(document.documentElement.style.colorScheme).toBe("light");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();

        const select = wrapper.get('select[data-theme-toggle="true"]');
        expect((select.element as HTMLSelectElement).value).toBe("system");
        await select.setValue("dark");
        expect(document.documentElement.classList.contains("dark")).toBe(true);
        expect(localStorage.getItem("simple-tickets-theme")).toBe("dark");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        await select.setValue("system");
        expect(localStorage.getItem("simple-tickets-theme")).toBeNull();

        const { session } = useAuth();
        session.value = { authenticated: true, permissions: ["accounts.manage", "reports.view"] };
        await flushPromises();
        expect(wrapper.find('a[href="/admin"]').exists()).toBe(true);
        expect(wrapper.find('a[href="/calendar"]').exists()).toBe(true);
        session.value = {
            authenticated: true,
            impersonating: true,
            user: { name: "Morgan" },
            permissions: ["tickets.view_own"],
        };
        await flushPromises();
        expect(wrapper.get('[role="status"]').text()).toContain("Morgan");
        expect(wrapper.get('[role="status"] button').text()).toContain("Stop impersonating");
        expect(wrapper.find('a[href="/admin"]').exists()).toBe(false);
        expect(wrapper.find('a[href="/calendar"]').exists()).toBe(false);
        wrapper.unmount();
    });

    it("preserves explicit preferences and handles unavailable storage", async () => {
        const router = createRouter({
            history: createMemoryHistory(),
            routes: [{ path: "/", component: { template: "<div />" } }],
        });
        await router.push("/");
        for (const saved of ["light", "dark"] as const) {
            localStorage.setItem("simple-tickets-theme", saved);
            const wrapper = mount(App, { global: { plugins: [router] } });
            await flushPromises();
            expect(
                (wrapper.get('select[data-theme-toggle="true"]').element as HTMLSelectElement)
                    .value,
            ).toBe(saved);
            expect(document.documentElement.dataset.theme).toBe(saved);
            wrapper.unmount();
        }
        const get = vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
            throw new Error("unavailable");
        });
        const set = vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
            throw new Error("unavailable");
        });
        try {
            const wrapper = mount(App, { global: { plugins: [router] } });
            await flushPromises();
            expect(
                (wrapper.get('select[data-theme-toggle="true"]').element as HTMLSelectElement)
                    .value,
            ).toBe("system");
            await wrapper.get('select[data-theme-toggle="true"]').setValue("dark");
            expect(document.documentElement.dataset.theme).toBe("dark");
            wrapper.unmount();
        } finally {
            get.mockRestore();
            set.mockRestore();
        }
    });

    it("refreshes once through the route guard when impersonation ends on the same page", async () => {
        const router = createRouter({
            history: createMemoryHistory(),
            routes: ["/tickets", "/login", "/admin", "/calendar"].map((path) => ({
                path,
                component: { template: "<div />" },
            })),
        });
        await router.push("/tickets");
        const { session, refresh } = useAuth();
        session.value = { authenticated: true, impersonating: true };
        const wrapper = mount(App, { global: { plugins: [router] } });
        await flushPromises();
        router.beforeEach(async () => {
            await refresh();
        });
        const fetchMock = vi
            .fn<(url: string) => Promise<Response>>()
            .mockResolvedValueOnce(Response.json({ authenticated: true }))
            .mockResolvedValueOnce(Response.json({ authenticated: true }));
        vi.stubGlobal("fetch", fetchMock);
        try {
            await wrapper.get('[role="status"] button').trigger("click");
            await flushPromises();
            expect(fetchMock.mock.calls.map(([url]) => url)).toEqual([
                "/api/auth/impersonate/stop",
                "/api/auth/me",
            ]);
            expect(wrapper.find('[role="status"]').exists()).toBe(false);
        } finally {
            wrapper.unmount();
            vi.unstubAllGlobals();
        }
    });

    it("includes darkreader-lock meta and enable-javascript.com noscript warning in index.html", () => {
        const indexHtml = readFileSync(resolve(process.cwd(), "index.html"), "utf-8");
        expect(indexHtml).toContain('<meta name="darkreader-lock" />');
        expect(indexHtml).toContain('<meta name="color-scheme" content="light dark" />');
        expect(indexHtml).toContain("<noscript>");
        expect(indexHtml).toContain("https://www.enable-javascript.com/");
    });
});

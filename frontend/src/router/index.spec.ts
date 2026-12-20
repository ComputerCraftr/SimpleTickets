import { beforeEach, describe, expect, it, vi } from "vitest";

const refresh = vi.hoisted(() => vi.fn());
vi.mock("../composables/useAuth", () => ({ useAuth: () => ({ refresh }) }));
vi.mock("../views/AdminAccountsView.vue", () => ({ default: { template: "<div />" } }));
vi.mock("../views/SignupView.vue", () => ({ default: { template: "<div />" } }));
vi.mock("../views/LoginView.vue", () => ({ default: { template: "<div />" } }));
vi.mock("../views/TicketsView.vue", () => ({ default: { template: "<div />" } }));
vi.mock("../views/CalendarStatsView.vue", () => ({ default: { template: "<div />" } }));

import { router } from "./index";

describe("route authorization", () => {
    beforeEach(() => {
        refresh.mockReset();
    });

    it("redirects guests to login and lets them visit signup", async () => {
        refresh.mockResolvedValue({ authenticated: false });
        await router.push("/tickets");
        expect(router.currentRoute.value.path).toBe("/login");
        await router.push("/signup");
        expect(router.currentRoute.value.path).toBe("/signup");
    });

    it("redirects signed-in users away from guest pages", async () => {
        refresh.mockResolvedValue({ authenticated: true, permissions: [] });
        await router.push("/login");
        expect(router.currentRoute.value.path).toBe("/tickets");
        await router.push("/signup");
        expect(router.currentRoute.value.path).toBe("/tickets");
    });

    it("requires reports permission for calendar", async () => {
        refresh.mockResolvedValue({ authenticated: true, permissions: [] });
        await router.push("/calendar");
        expect(router.currentRoute.value.path).toBe("/tickets");
        refresh.mockResolvedValue({ authenticated: true, permissions: ["reports.view"] });
        await router.push("/calendar");
        expect(router.currentRoute.value.path).toBe("/calendar");
    });

    it("accepts each admin permission and denies other users", async () => {
        refresh.mockResolvedValue({ authenticated: true, permissions: [] });
        await router.push("/admin");
        expect(router.currentRoute.value.path).toBe("/tickets");
        for (const permission of ["accounts.manage", "sites.manage", "accounts.impersonate"]) {
            refresh.mockResolvedValue({ authenticated: true, permissions: [permission] });
            await router.push("/admin");
            expect(router.currentRoute.value.path).toBe("/admin");
            await router.push("/tickets");
        }
    });

    it("fails closed on session errors while leaving sign-in available", async () => {
        refresh.mockRejectedValue(new Error("Network unavailable"));
        await router.push("/calendar");
        expect(router.currentRoute.value.path).toBe("/login");
        await router.push("/signup");
        expect(router.currentRoute.value.path).toBe("/signup");
    });
});

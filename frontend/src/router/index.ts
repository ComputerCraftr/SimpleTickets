import { permission, canAccessAdmin } from "../access";
import { createRouter, createWebHistory } from "vue-router";
import AdminAccountsView from "../views/AdminAccountsView.vue";
import SignupView from "../views/SignupView.vue";
import LoginView from "../views/LoginView.vue";
import { useAuth } from "../composables/useAuth";
import TicketsView from "../views/TicketsView.vue";
import CalendarStatsView from "../views/CalendarStatsView.vue";

export const routes = [
    { path: "/profile", name: "profile", component: () => import("../views/ProfileView.vue") },
    {
        path: "/inventory",
        name: "inventory",
        component: () => import("../views/InventoryView.vue"),
    },
    { path: "/admin", name: "admin", component: AdminAccountsView },
    { path: "/login", name: "login", component: LoginView },
    { path: "/signup", name: "signup", component: SignupView },
    {
        path: "/",
        name: "home",
        component: TicketsView,
    },
    {
        path: "/tickets",
        name: "tickets",
        component: TicketsView,
    },
    {
        path: "/calendar",
        name: "calendar",
        component: CalendarStatsView,
    },
];

export const router = createRouter({
    history: createWebHistory(),
    routes,
});

router.beforeEach(async (to) => {
    try {
        const auth = await useAuth().refresh();
        if (to.name === "login" || to.name === "signup")
            return auth.authenticated ? "/tickets" : true;
        if (!auth.authenticated) return "/login";
        if (to.name === "inventory" && !auth.permissions?.includes("inventory.view"))
            return "/tickets";
        if (to.name === "admin" && !canAccessAdmin(auth.permissions)) return "/tickets";
        if (to.name === "calendar" && !auth.permissions?.includes(permission.viewReports)) {
            return "/tickets";
        }
    } catch {
        if (to.name !== "login" && to.name !== "signup") return "/login";
    }
    return true;
});

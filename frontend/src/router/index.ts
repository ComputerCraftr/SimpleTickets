import { createRouter, createWebHistory } from "vue-router";
import TicketsView from "../views/TicketsView.vue";
import CalendarStatsView from "../views/CalendarStatsView.vue";

export const routes = [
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

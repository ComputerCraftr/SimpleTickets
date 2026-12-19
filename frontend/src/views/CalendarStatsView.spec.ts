import { describe, it, expect, vi, beforeEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { axe } from "vitest-axe";
import CalendarStatsView from "./CalendarStatsView.vue";
import * as api from "../services/api";
import type {
    CalendarStatsResponse,
    MetaResponse,
    PaginatedTicketsResponse,
} from "../types/tickets";

vi.mock("../services/api", async (importOriginal) => {
    const actual = await importOriginal<typeof import("../services/api")>();
    return {
        ...actual,
        fetchMeta: vi.fn(),
        fetchCalendarStats: vi.fn(),
        searchTickets: vi.fn(),
    };
});

const sampleMeta: MetaResponse = {
    statuses: [],
    priorities: [{ id: 1, name: "High", displayOrder: 1, color: "#d97706" }],
    types: [],
    sources: [],
    inboxes: [{ id: 1, name: "Support" }],
    threadTypes: [],
    agents: [],
    customers: [],
    companies: [],
};

const sampleCalendar: CalendarStatsResponse = {
    startDate: "2026-09-01",
    endDate: "2026-09-30",
    summary: {
        totalTickets: 5,
        openTickets: 2,
        resolvedTickets: 3,
        highPriorityTickets: 1,
        avgResponseTimeMins: 18,
        avgResolutionTimeMins: 75,
        busiestDate: "2026-09-10",
        busiestDayCount: 3,
    },
    days: [
        {
            date: "2026-09-10",
            totalCreated: 3,
            openCount: 1,
            resolvedCount: 2,
            highPriorityCount: 1,
            avgResponseTimeMins: 15,
            avgResolutionTimeMins: 60,
        },
    ],
};

const sampleDayTickets: PaginatedTicketsResponse = {
    count: 1,
    page: 1,
    perPage: 50,
    items: [
        {
            id: 404,
            subject: "VPN disconnect",
            createdAt: "2026-09-10T11:00:00Z",
            updatedAt: "2026-09-10T12:00:00Z",
            customerId: 1,
            customerName: "Jordan Lee",
            customerEmail: "jordan@example.org",
            assignedToId: null,
            assignedToName: null,
            statusId: 1,
            statusCode: "active",
            statusName: "Active",
            statusColor: "#16a34a",
            priorityId: 1,
            priorityName: "High",
            priorityColor: "#d97706",
            inboxId: 1,
            inboxName: "Support",
        },
    ],
};

const makeRouter = async () => {
    const router = createRouter({
        history: createMemoryHistory(),
        routes: [
            { path: "/calendar", component: CalendarStatsView },
            { path: "/tickets", component: { template: "<div>Tickets</div>" } },
        ],
    });
    await router.push("/calendar");
    await router.isReady();
    return router;
};

describe("CalendarStatsView.vue", () => {
    beforeEach(() => {
        vi.clearAllMocks();
        document.documentElement.classList.remove("dark");
        vi.mocked(api.fetchMeta).mockResolvedValue(sampleMeta);
        vi.mocked(api.fetchCalendarStats).mockResolvedValue(sampleCalendar);
        vi.mocked(api.searchTickets).mockResolvedValue(sampleDayTickets);
    });

    it("renders summary KPIs, drills into a selected day, and passes Light/Dark WCAG axe audits", async () => {
        const router = await makeRouter();
        const wrapper = mount(CalendarStatsView, {
            attachTo: document.body,
            global: { plugins: [router] },
        });
        await flushPromises();

        expect(wrapper.text()).toContain("Ticket Statistics Calendar");
        expect(wrapper.text()).toContain("2026-09-10 (3)");
        expect(await axe(wrapper.element)).toHaveNoViolations();

        const dayBtn = wrapper.find('button[data-date="2026-09-10"]');
        await dayBtn.trigger("click");
        await flushPromises();

        expect(wrapper.text()).toContain("Tickets on 2026-09-10");
        expect(wrapper.text()).toContain("#404");
        expect(wrapper.text()).toContain("VPN disconnect");

        document.documentElement.classList.add("dark");
        expect(await axe(wrapper.element)).toHaveNoViolations();

        wrapper.unmount();
    });
});

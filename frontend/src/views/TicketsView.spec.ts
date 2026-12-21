import { describe, it, expect, vi, beforeEach } from "vitest";
import { mount, flushPromises } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { axe } from "vitest-axe";
import { useAuth } from "../composables/useAuth";
import TicketsView from "./TicketsView.vue";
import * as api from "../services/api";
import type { MetaResponse, PaginatedTicketsResponse, TicketDetail } from "../types/tickets";

vi.mock("../services/api", async (importOriginal) => {
    const actual = await importOriginal<typeof import("../services/api")>();
    return {
        ...actual,
        fetchMeta: vi.fn(),
        searchTickets: vi.fn(),
        fetchTicketDetail: vi.fn(),
        createTicket: vi.fn(),
        updateTicket: vi.fn(),
        deleteTicket: vi.fn(),
        createTicketThread: vi.fn(),
    };
});

const sampleMeta: MetaResponse = {
    statuses: [
        {
            id: 1,
            code: "active",
            name: "Active",
            displayOrder: 1,
            color: "#16a34a",
            state: "active",
        },
        {
            id: 2,
            code: "closed",
            name: "Closed",
            displayOrder: 2,
            color: "#64748b",
            state: "active",
        },
    ],
    priorities: [
        { id: 1, name: "Normal", displayOrder: 1, color: "#2563eb" },
        { id: 2, name: "High", displayOrder: 2, color: "#d97706" },
    ],
    types: [{ id: 1, name: "Problem", displayOrder: 1, state: "active" }],
    sources: [{ id: 1, name: "Email" }],
    inboxes: [{ id: 1, name: "Support" }],
    threadTypes: [
        { id: 1, name: "Message", isDefaultVisible: true },
        { id: 2, name: "Note", isDefaultVisible: true },
        { id: 3, name: "EventInfo", isDefaultVisible: false },
    ],
    agents: [],
    customers: [],
    companies: [],
    siteLocations: [{ id: 4, name: "Branch", companyId: 2, companyName: "North" }],
};

const sampleList: PaginatedTicketsResponse = {
    count: 2,
    page: 1,
    perPage: 20,
    items: [
        {
            id: 102,
            subject: "Password login issue",
            createdAt: "2026-09-02T09:00:00Z",
            updatedAt: "2026-09-02T09:30:00Z",
            customerId: 1,
            requesterId: 1,
            siteLocationId: 4,
            siteLocationName: "Branch",
            siteLocationCode: "BR",
            siteAddressSummary: null,
            companyId: 2,
            companyName: "North",
            customerName: "Alex Customer",
            customerEmail: "alex@example.org",
            assignedToId: null,
            assignedToName: null,
            statusId: 1,
            statusCode: "active",
            statusName: "Active",
            statusColor: "#16a34a",
            priorityId: 2,
            priorityName: "High",
            priorityColor: "#d97706",
            inboxId: 1,
            inboxName: "Support",
        },
        {
            id: 101,
            subject: "Chromebook password reset",
            createdAt: "2026-09-01T08:00:00Z",
            updatedAt: "2026-09-01T10:00:00Z",
            customerId: 1,
            requesterId: 1,
            siteLocationId: 4,
            siteLocationName: "Branch",
            siteLocationCode: "BR",
            siteAddressSummary: null,
            companyId: 2,
            companyName: "North",
            customerName: "Alex Customer",
            customerEmail: "alex@example.org",
            assignedToId: 1,
            assignedToName: "Pat Agent",
            statusId: 2,
            statusCode: "closed",
            statusName: "Closed",
            statusColor: "#64748b",
            priorityId: 2,
            priorityName: "High",
            priorityColor: "#d97706",
            inboxId: 1,
            inboxName: "Support",
        },
    ],
};

const sampleDetail: TicketDetail = {
    ticket: {
        ...sampleList.items[1]!,
        mergedToTicketID: null,
        typeId: 1,
        typeName: "Problem",
        sourceId: 1,
        sourceName: "Email",
        responseTimeMins: 15,
        resolutionTimeMins: 120,
    },
    tags: ["hardware"],
    threads: [
        {
            id: 1,
            threadTypeId: 1,
            threadTypeName: "Message",
            isDefaultVisible: true,
            authorType: "customer",
            authorName: "Alex Customer",
            authorEmail: "alex@example.org",
            authorRole: null,
            body: "<p>Need <strong>help</strong></p><script>window.xss=1</script>",
            createdAt: "2026-09-01T08:00:00Z",
            updatedAt: "2026-09-01T08:00:00Z",
            statusName: null,
            assignedToName: null,
            attachments: [],
        },
        {
            id: 2,
            threadTypeId: 2,
            threadTypeName: "Note",
            isDefaultVisible: true,
            authorType: "agent",
            authorName: "Pat Agent",
            authorEmail: "pat@example.org",
            authorRole: "Agent",
            body: "<p>Internal note</p>",
            createdAt: "2026-09-01T08:15:00Z",
            updatedAt: "2026-09-01T08:15:00Z",
            statusName: "Active",
            assignedToName: "Pat Agent",
            attachments: [],
        },
        {
            id: 3,
            threadTypeId: 3,
            threadTypeName: "EventInfo",
            isDefaultVisible: false,
            authorType: "system",
            authorName: "System",
            authorEmail: null,
            authorRole: null,
            body: "Closed automatically",
            createdAt: "2026-09-01T10:00:00Z",
            updatedAt: "2026-09-01T10:00:00Z",
            statusName: "Closed",
            assignedToName: null,
            attachments: [],
        },
    ],
};

const makeRouter = async () => {
    const router = createRouter({
        history: createMemoryHistory(),
        routes: [
            { path: "/tickets", component: TicketsView },
            { path: "/", component: TicketsView },
        ],
    });
    await router.push("/tickets");
    await router.isReady();
    return router;
};

describe("TicketsView.vue", () => {
    beforeEach(() => {
        vi.clearAllMocks();
        useAuth().session.value = {
            authenticated: true,
            permissions: ["tickets.manage", "tickets.create"],
        };
        document.documentElement.classList.remove("dark");
        vi.mocked(api.fetchMeta).mockResolvedValue(sampleMeta);
    });

    it("offers sites to customers without requester controls", async () => {
        useAuth().session.value = {
            authenticated: true,
            permissions: ["tickets.create", "tickets.view_own"],
        };
        const wrapper = mount(TicketsView, {
            attachTo: document.body,
            global: { plugins: [await makeRouter()] },
        });
        await flushPromises();
        await wrapper
            .findAll("button")
            .find((b) => b.text() === "New Ticket")!
            .trigger("click");
        expect(wrapper.get("#createSite").text()).toContain("Branch");
        expect(wrapper.find("#createCustomerFirst").exists()).toBe(false);
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        wrapper.unmount();
    });

    it("passes WCAG axe audit on the search form in Light and Dark mode", async () => {
        const router = await makeRouter();
        const wrapper = mount(TicketsView, {
            attachTo: document.body,
            global: { plugins: [router] },
        });
        await flushPromises();
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();
        wrapper.unmount();

        document.documentElement.classList.add("dark");
        const darkWrapper = mount(TicketsView, {
            attachTo: document.body,
            global: { plugins: [router] },
        });
        await flushPromises();
        expect(await axe(darkWrapper.element as Element)).toHaveNoViolations();
        darkWrapper.unmount();
    });

    it("searches tickets, opens detail, sanitizes HTML, toggles system events, and passes axe audit", async () => {
        vi.mocked(api.searchTickets).mockResolvedValueOnce(sampleList);
        vi.mocked(api.fetchTicketDetail).mockResolvedValueOnce(sampleDetail);

        const router = await makeRouter();
        const wrapper = mount(TicketsView, {
            attachTo: document.body,
            global: { plugins: [router] },
        });
        await flushPromises();

        await wrapper.find("#ticketSubject").setValue("password");
        await wrapper.find("form").trigger("submit");
        await flushPromises();

        expect(wrapper.text()).toContain("2 tickets found");
        expect(wrapper.text()).toContain("#102");
        expect(wrapper.text()).toContain("North · Branch");
        expect(wrapper.text()).toContain("#101");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();

        const ticketButtons = wrapper.findAll("#ticketList button");
        await ticketButtons[1]!.trigger("click");
        await flushPromises();

        expect(wrapper.text()).toContain("Ticket #101");
        expect(wrapper.text()).toContain("Internal note");
        expect(wrapper.html()).not.toContain("<script");
        expect(wrapper.text()).not.toContain("Closed automatically");
        expect(await axe(wrapper.element as Element)).toHaveNoViolations();

        const toggleBtn = wrapper
            .findAll("button")
            .find((b) => b.text().includes("Show System Events"));
        expect(toggleBtn).toBeDefined();
        await toggleBtn!.trigger("click");
        await flushPromises();
        expect(wrapper.text()).toContain("Closed automatically");

        const backListBtn = wrapper.find('button[aria-label="Back to List"]');
        await backListBtn.trigger("click");
        await flushPromises();
        expect(wrapper.text()).toContain("Select a Ticket");

        wrapper.unmount();
    });
});

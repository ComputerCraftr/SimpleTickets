import { describe, it, expect, beforeEach } from "vitest";
import { mount } from "@vue/test-utils";
import { axe } from "vitest-axe";
import TicketStatsCalendar from "./TicketStatsCalendar.vue";
import type { CalendarDayStat } from "../types/tickets";

const sampleStats: CalendarDayStat[] = [
    {
        date: "2026-09-01",
        totalCreated: 4,
        openCount: 1,
        resolvedCount: 3,
        highPriorityCount: 1,
        avgResponseTimeMins: 15,
        avgResolutionTimeMins: 90,
    },
    {
        date: "2026-09-02",
        totalCreated: 2,
        openCount: 2,
        resolvedCount: 0,
        highPriorityCount: 0,
        avgResponseTimeMins: 25,
        avgResolutionTimeMins: null,
    },
    {
        date: "2026-10-05",
        totalCreated: 3,
        openCount: 0,
        resolvedCount: 3,
        highPriorityCount: 0,
        avgResponseTimeMins: 10,
        avgResolutionTimeMins: 45,
    },
];

describe("TicketStatsCalendar.vue", () => {
    beforeEach(() => {
        document.documentElement.classList.remove("dark");
    });

    it("passes WCAG axe audit in Light and Dark mode", async () => {
        const lightWrapper = mount(TicketStatsCalendar, {
            attachTo: document.body,
            props: {
                startDate: "2026-09-01",
                endDate: "2026-10-31",
                selectedDate: "2026-09-01",
                dailyStats: sampleStats,
            },
        });
        expect(await axe(lightWrapper.element as Element)).toHaveNoViolations();
        lightWrapper.unmount();

        document.documentElement.classList.add("dark");
        const darkWrapper = mount(TicketStatsCalendar, {
            attachTo: document.body,
            props: {
                startDate: "2026-09-01",
                endDate: "2026-10-31",
                selectedDate: "2026-09-01",
                dailyStats: sampleStats,
            },
        });
        expect(await axe(darkWrapper.element as Element)).toHaveNoViolations();
        darkWrapper.unmount();
    });

    it("renders month grids, status dots, out-of-bounds states, and emits select-date", async () => {
        const wrapper = mount(TicketStatsCalendar, {
            props: {
                startDate: "2026-09-01",
                endDate: "2026-10-10",
                selectedDate: null,
                dailyStats: sampleStats,
            },
        });

        expect(wrapper.text()).toContain("September 2026");
        expect(wrapper.text()).toContain("October 2026");

        const urgentDay = wrapper.find('button[data-date="2026-09-01"]');
        expect(urgentDay.attributes("data-ticket-count")).toBe("4");
        expect(urgentDay.find('[data-status-dot="urgent"]').exists()).toBe(true);

        const openDay = wrapper.find('button[data-date="2026-09-02"]');
        expect(openDay.find('[data-status-dot="open"]').exists()).toBe(true);

        const resolvedDay = wrapper.find('button[data-date="2026-10-05"]');
        expect(resolvedDay.find('[data-status-dot="resolved"]').exists()).toBe(true);

        const outOfBoundsDay = wrapper.find('button[data-date="2026-10-20"]');
        expect(outOfBoundsDay.attributes("disabled")).toBeDefined();

        await urgentDay.trigger("click");
        expect(wrapper.emitted("select-date")).toEqual([["2026-09-01"]]);
    });
});

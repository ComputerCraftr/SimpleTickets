<script setup lang="ts">
import { computed, onMounted, reactive, ref } from "vue";
import { useRouter } from "vue-router";
import {
    ApiError,
    fetchCalendarStats,
    fetchReports,
    statsUrl,
    type Reports,
    fetchMeta,
    searchTickets,
} from "../services/api";
import type {
    CalendarDayStat,
    CalendarStatsResponse,
    MetaResponse,
    TicketSummary,
} from "../types/tickets";
import BaseCard from "../components/ui/BaseCard.vue";
import PageHeader from "../components/ui/PageHeader.vue";
import InputLabel from "../components/ui/InputLabel.vue";
import TextInput from "../components/ui/TextInput.vue";
import PrimaryButton from "../components/ui/PrimaryButton.vue";
import StatusMessage from "../components/ui/StatusMessage.vue";
import LoadingSpinner from "../components/ui/LoadingSpinner.vue";
import TicketStatsCalendar from "../components/TicketStatsCalendar.vue";

const router = useRouter();

const currentYear = new Date().getFullYear();

const filters = reactive({
    start: `${currentYear}-01-01`,
    end: `${currentYear}-12-31`,
    companyId: "",
    siteLocationId: "",
    inboxId: "",
    priorityId: "",
});

const meta = ref<MetaResponse>({
    statuses: [],
    priorities: [],
    types: [],
    sources: [],
    inboxes: [],
    threadTypes: [],
    agents: [],
    customers: [],
    companies: [],
});

const applied = ref({ ...filters });
const reports = ref<Reports | null>(null);
const sites = computed(() =>
    (meta.value.siteLocations ?? []).filter(
        (site) => !filters.companyId || String(site.companyId) === filters.companyId,
    ),
);
const stats = ref<CalendarStatsResponse | null>(null);
const selectedDate = ref<string | null>(null);
const selectedDayTickets = ref<TicketSummary[]>([]);
const isLoadingStats = ref(false);
const isLoadingDayTickets = ref(false);
const errorMessages = ref<string[]>([]);

const selectedDayStat = computed<CalendarDayStat | null>(() => {
    if (!selectedDate.value || !stats.value) return null;
    return stats.value.days.find((d) => d.date === selectedDate.value) ?? null;
});

const clearMessages = () => {
    errorMessages.value = [];
};

const handleError = (err: unknown) => {
    if (err instanceof ApiError) {
        errorMessages.value = err.errors;
    } else if (err instanceof Error) {
        errorMessages.value = [err.message];
    } else {
        errorMessages.value = ["Unable to load calendar statistics."];
    }
};

const loadCalendarStats = async () => {
    clearMessages();
    isLoadingStats.value = true;
    selectedDate.value = null;
    selectedDayTickets.value = [];
    const requested = { ...filters };
    stats.value = null;
    reports.value = null;
    try {
        const [calendar, breakdown] = await Promise.all([
            fetchCalendarStats(requested),
            fetchReports(requested),
        ]);
        applied.value = requested;
        stats.value = calendar;
        reports.value = breakdown;
    } catch (err) {
        handleError(err);
    } finally {
        isLoadingStats.value = false;
    }
};

const handleSelectDate = async (isoDate: string) => {
    selectedDate.value = isoDate;
    isLoadingDayTickets.value = true;
    clearMessages();
    try {
        const res = await searchTickets({
            date: isoDate,
            siteLocationId: applied.value.siteLocationId || undefined,
            companyId: applied.value.companyId || undefined,
            inboxId: applied.value.inboxId || undefined,
            priorityId: applied.value.priorityId || undefined,
            page: 1,
            perPage: 50,
        });
        selectedDayTickets.value = res.items;
    } catch (err) {
        handleError(err);
    } finally {
        isLoadingDayTickets.value = false;
    }
};

const openTicketDetail = (ticketId: number) => {
    router.push({ path: "/tickets", query: { ticketId: String(ticketId) } });
};

const formatMinutes = (mins: number | null): string => {
    if (mins === null) return "—";
    if (mins < 60) return `${mins}m`;
    const h = Math.floor(mins / 60);
    const m = mins % 60;
    return m === 0 ? `${h}h` : `${h}h ${m}m`;
};

const tables = computed(() => {
    const r = reports.value;
    if (!r) return [];
    const totals = ["Total", "Open", "Resolved"];
    return [
        {
            title: "By Site Location",
            headers: ["Site", ...totals, "Response", "Resolution"],
            rows: r.bySiteLocation.map((x) => [
                x.siteName,
                x.totalTickets,
                x.openTickets,
                x.resolvedTickets,
                formatMinutes(x.avgResponseTimeMins),
                formatMinutes(x.avgResolutionTimeMins),
            ]),
        },
        {
            title: "By Company",
            headers: ["Company", ...totals],
            rows: r.byCompany.map((x) => [
                x.companyName,
                x.totalTickets,
                x.openTickets,
                x.resolvedTickets,
            ]),
        },
        {
            title: "By Agent",
            headers: ["Agent", "Assigned", "Open", "Resolved", "Resolution"],
            rows: r.byAgent.map((x) => [
                x.agentName,
                x.totalAssigned,
                x.openTickets,
                x.resolvedTickets,
                formatMinutes(x.avgResolutionTimeMins),
            ]),
        },
        ...(["Status", "Priority"] as const).map((label) => ({
            title: "By " + label,
            headers: [label, "Tickets"],
            rows: r[`by${label}`].map((x) => [x.label, x.count]),
        })),
    ];
});

onMounted(async () => {
    try {
        meta.value = await fetchMeta();
    } catch {
        // Non-fatal; filters remain usable with defaults
    }
    await loadCalendarStats();
});
</script>

<template>
    <section aria-label="Ticket Statistics Calendar" class="space-y-6 w-full">
        <BaseCard>
            <PageHeader
                id="calendarStatsHeader"
                title="Ticket Statistics Calendar"
                description="Explore daily ticket volume, open vs. resolved status, and SLA response metrics across months."
            />

            <StatusMessage :errors="errorMessages" :successes="[]" @clear="clearMessages" />

            <form
                @submit.prevent="loadCalendarStats"
                class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-4 items-end"
            >
                <div>
                    <InputLabel for-id="statsStart" value="Start Date" />
                    <TextInput id="statsStart" type="date" v-model="filters.start" required />
                </div>
                <div>
                    <InputLabel for-id="statsEnd" value="End Date" />
                    <TextInput id="statsEnd" type="date" v-model="filters.end" required />
                </div>
                <div>
                    <InputLabel for-id="statsInbox" value="Inbox" />
                    <select
                        id="statsInbox"
                        v-model="filters.inboxId"
                        class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                    >
                        <option value="">All Inboxes</option>
                        <option v-for="ib in meta.inboxes" :key="ib.id" :value="String(ib.id)">
                            {{ ib.name }}
                        </option>
                    </select>
                </div>
                <div>
                    <InputLabel for-id="statsPriority" value="Priority" />
                    <select
                        id="statsPriority"
                        v-model="filters.priorityId"
                        class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                    >
                        <option value="">All Priorities</option>
                        <option v-for="p in meta.priorities" :key="p.id" :value="String(p.id)">
                            {{ p.name }}
                        </option>
                    </select>
                </div>
                <div>
                    <InputLabel for-id="statsCompany" value="Company" />
                    <select
                        id="statsCompany"
                        v-model="filters.companyId"
                        @change="filters.siteLocationId = ''"
                        class="w-full rounded-md border p-2 dark:bg-slate-900"
                    >
                        <option value="">All companies</option>
                        <option
                            v-for="company in meta.companies"
                            :key="company.id"
                            :value="String(company.id)"
                        >
                            {{ company.name }}
                        </option>
                    </select>
                </div>
                <div>
                    <InputLabel for-id="statsSite" value="Site location" />
                    <select
                        id="statsSite"
                        v-model="filters.siteLocationId"
                        class="w-full rounded-md border p-2 dark:bg-slate-900"
                    >
                        <option value="">All sites</option>
                        <option v-for="site in sites" :key="site.id" :value="String(site.id)">
                            {{ site.name }}
                        </option>
                    </select>
                </div>
                <PrimaryButton type="submit" :disabled="isLoadingStats"
                    >Update Calendar</PrimaryButton
                >
            </form>
        </BaseCard>

        <!-- Summary KPI Cards -->
        <div
            v-if="stats"
            class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-4"
            role="region"
            aria-label="Period summary statistics"
        >
            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    Total Tickets
                </span>
                <span class="text-2xl font-bold text-slate-900 dark:text-slate-50">
                    {{ stats.summary.totalTickets.toLocaleString() }}
                </span>
            </BaseCard>

            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    Open
                </span>
                <span class="text-2xl font-bold text-amber-700 dark:text-amber-300">
                    {{ stats.summary.openTickets.toLocaleString() }}
                </span>
            </BaseCard>

            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    Resolved
                </span>
                <span class="text-2xl font-bold text-emerald-700 dark:text-emerald-300">
                    {{ stats.summary.resolvedTickets.toLocaleString() }}
                </span>
            </BaseCard>

            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    High / Urgent
                </span>
                <span class="text-2xl font-bold text-red-700 dark:text-red-300">
                    {{ stats.summary.highPriorityTickets.toLocaleString() }}
                </span>
            </BaseCard>

            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    Avg Response
                </span>
                <span class="text-2xl font-bold text-slate-900 dark:text-slate-50">
                    {{ formatMinutes(stats.summary.avgResponseTimeMins) }}
                </span>
            </BaseCard>

            <BaseCard padding-class="p-4" gap-class="space-y-1">
                <span
                    class="text-xs font-semibold uppercase tracking-wide text-slate-700 dark:text-slate-300"
                >
                    Busiest Day
                </span>
                <span class="text-base font-bold text-slate-900 dark:text-slate-50">
                    {{
                        stats.summary.busiestDate
                            ? `${stats.summary.busiestDate} (${stats.summary.busiestDayCount})`
                            : "—"
                    }}
                </span>
            </BaseCard>
        </div>

        <LoadingSpinner v-if="isLoadingStats" message="Loading ticket statistics..." />

        <!-- Multi-month Calendar Grid -->
        <TicketStatsCalendar
            v-if="!isLoadingStats && stats"
            :start-date="stats.startDate"
            :end-date="stats.endDate"
            :selected-date="selectedDate"
            :daily-stats="stats.days"
            @select-date="handleSelectDate"
        />

        <!-- Selected Day Drill-down -->
        <BaseCard v-if="selectedDate" as="section" aria-labelledby="selectedDayHeading">
            <div class="flex flex-wrap items-center justify-between gap-2">
                <h2
                    id="selectedDayHeading"
                    class="text-lg font-bold text-slate-900 dark:text-slate-50"
                >
                    Tickets on {{ selectedDate }}
                </h2>
                <p v-if="selectedDayStat" class="text-sm text-slate-700 dark:text-slate-200">
                    {{ selectedDayStat.totalCreated }} total &bull;
                    {{ selectedDayStat.openCount }} open &bull;
                    {{ selectedDayStat.resolvedCount }} resolved
                </p>
            </div>

            <LoadingSpinner v-if="isLoadingDayTickets" message="Loading day tickets..." />

            <p
                v-else-if="selectedDayTickets.length === 0"
                class="text-sm text-slate-700 dark:text-slate-300 py-3"
            >
                No tickets were created on {{ selectedDate }} for the active filters.
            </p>

            <ul
                v-else
                class="divide-y divide-slate-200 dark:divide-slate-700 border border-slate-200 dark:border-slate-700 rounded-md overflow-hidden"
            >
                <li v-for="ticket in selectedDayTickets" :key="ticket.id">
                    <button
                        type="button"
                        @click="openTicketDetail(ticket.id)"
                        class="w-full text-left py-3 px-4 hover:bg-slate-100 dark:hover:bg-slate-700/60 transition cursor-pointer flex flex-wrap items-center justify-between gap-2 focus:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-brand-600"
                    >
                        <div>
                            <span class="font-semibold text-slate-900 dark:text-slate-100">
                                #{{ ticket.id }} &mdash; {{ ticket.subject }}
                            </span>
                            <span
                                v-if="ticket.customerName"
                                class="block text-xs text-slate-700 dark:text-slate-300"
                            >
                                {{ ticket.customerName }}
                            </span>
                        </div>
                        <div class="flex items-center gap-2 text-xs font-semibold">
                            <span
                                v-if="ticket.priorityName"
                                class="px-2 py-0.5 rounded bg-slate-200 text-slate-900 dark:bg-slate-700 dark:text-slate-100"
                            >
                                {{ ticket.priorityName }}
                            </span>
                            <span
                                v-if="ticket.statusName"
                                class="px-2 py-0.5 rounded bg-brand-100 text-brand-900 dark:bg-brand-900 dark:text-brand-100"
                            >
                                {{ ticket.statusName }}
                            </span>
                        </div>
                    </button>
                </li>
            </ul>
        </BaseCard>
        <BaseCard v-if="reports">
            <div class="flex flex-wrap justify-between items-center gap-3">
                <h2 class="text-xl font-bold">Ticket reports</h2>
                <a :href="statsUrl('reports/csv', applied)" class="font-semibold underline" download
                    >Export CSV</a
                >
            </div>
            <div v-for="table in tables" :key="table.title" class="mt-5 overflow-x-auto">
                <table class="w-full text-sm text-left">
                    <caption class="font-semibold text-left py-2">
                        {{
                            table.title
                        }}
                    </caption>
                    <thead class="bg-slate-100 dark:bg-slate-800">
                        <tr>
                            <th
                                v-for="header in table.headers"
                                :key="header"
                                scope="col"
                                class="p-2"
                            >
                                {{ header }}
                            </th>
                        </tr>
                    </thead>
                    <tbody>
                        <tr
                            v-for="(row, index) in table.rows"
                            :key="index"
                            class="border-b border-slate-200 dark:border-slate-700"
                        >
                            <td v-for="(cell, col) in row" :key="col" class="p-2">{{ cell }}</td>
                        </tr>
                        <tr v-if="!table.rows.length">
                            <td :colspan="table.headers.length" class="p-2">
                                No matching tickets.
                            </td>
                        </tr>
                    </tbody>
                </table>
            </div>
        </BaseCard>
    </section>
</template>

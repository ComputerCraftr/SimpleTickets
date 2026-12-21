<script setup lang="ts">
import { defaultPageSize } from "../pagination";
import { permission } from "../access";
import { computed, onMounted, reactive, ref, watch } from "vue";
import { useRoute } from "vue-router";
import {
    ApiError,
    createTicket,
    createTicketThread,
    deleteTicket,
    fetchMeta,
    fetchTicketDetail,
    searchTickets,
    updateTicket,
} from "../services/api";
import { useAuth } from "../composables/useAuth";

import { sanitizeTicketHtml } from "../services/sanitizeHtml";
import type { MetaResponse, TicketDetail, TicketSummary, TicketThread } from "../types/tickets";
import BaseCard from "../components/ui/BaseCard.vue";
import PageHeader from "../components/ui/PageHeader.vue";
import InputLabel from "../components/ui/InputLabel.vue";
import TextInput from "../components/ui/TextInput.vue";
import PrimaryButton from "../components/ui/PrimaryButton.vue";
import StatusMessage from "../components/ui/StatusMessage.vue";
import LoadingSpinner from "../components/ui/LoadingSpinner.vue";
import PaginatedList from "../components/ui/PaginatedList.vue";

const route = useRoute();
const { session } = useAuth();
const isCustomer = computed(() => !session.value.permissions?.includes(permission.manageTickets));
const sites = computed(() => meta.value.siteLocations ?? []);

type ViewMode = "search" | "list" | "detail" | "create";

const viewMode = ref<ViewMode>("search");
const isLoading = ref(false);
const errorMessages = ref<string[]>([]);
const successMessages = ref<string[]>([]);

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

const searchForm = reactive({
    ticketId: "",
    subject: "",
    body: "",
    statusId: "",
    priorityId: "",
    inboxId: "",
    date: "",
    includeAllThreads: false,
});

const tickets = ref<TicketSummary[]>([]);
const totalCount = ref(0);
const currentPage = ref(1);
const itemsPerPage = ref(defaultPageSize);
const hasSearchList = ref(false);

const selectedTicket = ref<TicketDetail | null>(null);
const showAllThreads = ref(false);

const createForm = reactive({
    subject: "",
    body: "",
    siteLocationId: "",
    customerFirstName: "",
    customerLastName: "",
    customerEmail: "",
    inboxId: "",
    priorityId: "",
    typeId: "",
    tagsText: "",
});

const replyForm = reactive({
    body: "",
    threadTypeName: "Message",
    statusId: "",
});

const editStatusId = ref("");
const editPriorityId = ref("");

const hiddenThreadCount = computed(() => {
    if (!selectedTicket.value) return 0;
    return selectedTicket.value.threads.filter((t) => !t.isDefaultVisible).length;
});

const visibleThreads = computed(() => {
    if (!selectedTicket.value) return [];
    if (showAllThreads.value) return selectedTicket.value.threads;
    return selectedTicket.value.threads.filter((t) => t.isDefaultVisible);
});

const clearMessages = () => {
    errorMessages.value = [];
    successMessages.value = [];
};

const handleError = (err: unknown) => {
    if (err instanceof ApiError) {
        errorMessages.value = err.errors;
    } else if (err instanceof Error) {
        errorMessages.value = [err.message];
    } else {
        errorMessages.value = ["An unexpected error occurred."];
    }
};

const loadMeta = async () => {
    try {
        meta.value = await fetchMeta();
    } catch (err) {
        handleError(err);
    }
};

const runSearch = async (page = 1) => {
    clearMessages();
    isLoading.value = true;
    currentPage.value = page;
    try {
        const res = await searchTickets({
            ticketId: searchForm.ticketId.trim() || undefined,
            subject: searchForm.subject.trim() || undefined,
            body: searchForm.body.trim() || undefined,
            statusId: searchForm.statusId || undefined,
            priorityId: searchForm.priorityId || undefined,
            inboxId: searchForm.inboxId || undefined,
            date: searchForm.date || undefined,
            includeAllThreads: searchForm.includeAllThreads,
            page,
            perPage: itemsPerPage.value,
        });
        tickets.value = res.items;
        totalCount.value = res.count;
        hasSearchList.value = true;
        showAllThreads.value = searchForm.includeAllThreads;

        if (searchForm.ticketId.trim() && res.items.length === 1) {
            await openTicket(res.items[0]!.id);
            return;
        }

        viewMode.value = "list";
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const openTicket = async (ticketId: number) => {
    clearMessages();
    isLoading.value = true;
    try {
        const detail = await fetchTicketDetail(ticketId);
        selectedTicket.value = detail;
        editStatusId.value = detail.ticket.statusId ? String(detail.ticket.statusId) : "";
        editPriorityId.value = detail.ticket.priorityId ? String(detail.ticket.priorityId) : "";
        replyForm.statusId = editStatusId.value;
        viewMode.value = "detail";
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const handleCreateSubmit = async () => {
    clearMessages();
    isLoading.value = true;
    try {
        const tags = createForm.tagsText
            .split(",")
            .map((s) => s.trim())
            .filter(Boolean);

        const created = await createTicket({
            siteLocationId: createForm.siteLocationId
                ? Number(createForm.siteLocationId)
                : undefined,
            subject: createForm.subject.trim(),
            body: createForm.body.trim() || undefined,
            customerFirstName: createForm.customerFirstName.trim() || undefined,
            customerLastName: createForm.customerLastName.trim() || undefined,
            customerEmail: createForm.customerEmail.trim() || undefined,
            inboxId: createForm.inboxId ? Number(createForm.inboxId) : undefined,
            priorityId: createForm.priorityId ? Number(createForm.priorityId) : undefined,
            typeId: createForm.typeId ? Number(createForm.typeId) : undefined,
            tags,
        });

        createForm.subject = "";
        createForm.body = "";
        createForm.customerFirstName = "";
        createForm.customerLastName = "";
        createForm.customerEmail = "";
        createForm.tagsText = "";

        selectedTicket.value = created;
        editStatusId.value = created.ticket.statusId ? String(created.ticket.statusId) : "";
        editPriorityId.value = created.ticket.priorityId ? String(created.ticket.priorityId) : "";
        replyForm.statusId = editStatusId.value;
        successMessages.value = [`Ticket #${created.ticket.id} created.`];
        viewMode.value = "detail";
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const handleUpdateMeta = async () => {
    if (!selectedTicket.value) return;
    clearMessages();
    isLoading.value = true;
    try {
        const updated = await updateTicket(selectedTicket.value.ticket.id, {
            statusId: editStatusId.value ? Number(editStatusId.value) : undefined,
            priorityId: editPriorityId.value ? Number(editPriorityId.value) : undefined,
        });
        selectedTicket.value = updated;
        successMessages.value = ["Ticket details updated."];
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const handleReplySubmit = async () => {
    if (!selectedTicket.value) return;
    clearMessages();
    isLoading.value = true;
    try {
        await createTicketThread(selectedTicket.value.ticket.id, {
            body: replyForm.body.trim(),
            threadTypeName: isCustomer.value ? "Message" : replyForm.threadTypeName,
            statusId:
                !isCustomer.value && replyForm.statusId ? Number(replyForm.statusId) : undefined,
        });
        replyForm.body = "";
        const refreshed = await fetchTicketDetail(selectedTicket.value.ticket.id);
        selectedTicket.value = refreshed;
        editStatusId.value = refreshed.ticket.statusId ? String(refreshed.ticket.statusId) : "";
        successMessages.value = ["Response added."];
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const handleDeleteTicket = async () => {
    if (!selectedTicket.value) return;
    clearMessages();
    isLoading.value = true;
    try {
        const id = selectedTicket.value.ticket.id;
        await deleteTicket(id);
        selectedTicket.value = null;
        tickets.value = tickets.value.filter((t) => t.id !== id);
        totalCount.value = Math.max(0, totalCount.value - 1);
        successMessages.value = [`Ticket #${id} deleted.`];
        viewMode.value = hasSearchList.value ? "list" : "search";
    } catch (err) {
        handleError(err);
    } finally {
        isLoading.value = false;
    }
};

const handlePageChange = async (page: number) => {
    await runSearch(page);
};

const handlePerPageChange = async (perPage: number) => {
    itemsPerPage.value = perPage;
    await runSearch(1);
};

const backToList = () => {
    clearMessages();
    viewMode.value = "list";
};

const backToSearch = () => {
    clearMessages();
    viewMode.value = "search";
};

const formatDateTime = (value: string | null): string => {
    if (!value) return "—";
    const normalized = value.includes("T") ? value : value.replace(" ", "T");
    const parsed = new Date(normalized);
    if (Number.isNaN(parsed.getTime())) return value;
    return parsed.toLocaleString("en-US", {
        year: "numeric",
        month: "short",
        day: "numeric",
        hour: "numeric",
        minute: "2-digit",
    });
};

const bytesPerKiB = 1024;
const bytesPerMiB = bytesPerKiB * bytesPerKiB;
const formatFileSize = (bytes: number | null): string => {
    if (bytes === null || bytes < 0) return "";
    if (bytes < bytesPerKiB) return `${bytes} B`;
    if (bytes < bytesPerMiB) return `${(bytes / bytesPerKiB).toFixed(1)} KB`;
    return `${(bytes / bytesPerMiB).toFixed(1)} MB`;
};

const authorBadgeClass = (authorType: TicketThread["authorType"]): string => {
    switch (authorType) {
        case "customer":
            return "bg-blue-100 text-blue-900 dark:bg-blue-950 dark:text-blue-100";
        case "agent":
            return "bg-emerald-100 text-emerald-900 dark:bg-emerald-950 dark:text-emerald-100";
        case "system":
            return "bg-slate-200 text-slate-900 dark:bg-slate-700 dark:text-slate-100";
        default:
            return "bg-slate-200 text-slate-900 dark:bg-slate-700 dark:text-slate-100";
    }
};

const authorBadgeLabel = (thread: TicketThread): string => {
    switch (thread.authorType) {
        case "customer":
            return "Customer";
        case "agent":
            return thread.authorRole ? `Agent (${thread.authorRole})` : "Agent";
        case "system":
            return "System";
        default:
            return "Archived Author";
    }
};

const threadCardClass = (thread: TicketThread): string => {
    if (thread.threadTypeName.toLowerCase() === "note") {
        return "border-amber-300 bg-amber-50 dark:border-amber-700 dark:bg-amber-950/30";
    }
    if (!thread.isDefaultVisible) {
        return "border-slate-200 bg-slate-50 dark:border-slate-700 dark:bg-slate-900/50";
    }
    return "border-slate-300 bg-white dark:border-slate-700 dark:bg-slate-800";
};

const applyRouteQuery = async () => {
    const qTicketId = typeof route.query.ticketId === "string" ? route.query.ticketId : "";
    const qDate = typeof route.query.date === "string" ? route.query.date : "";
    if (qTicketId && /^\d+$/.test(qTicketId)) {
        await openTicket(Number(qTicketId));
    } else if (qDate) {
        searchForm.date = qDate;
        await runSearch(1);
    }
};

onMounted(async () => {
    await loadMeta();
    await applyRouteQuery();
});

watch(
    () => route.query,
    async () => {
        await applyRouteQuery();
    },
);
</script>

<template>
    <section aria-label="Support Tickets" class="flex flex-col space-y-6 w-full">
        <!-- Search Form -->
        <BaseCard v-if="viewMode === 'search'" class="max-w-2xl w-full mx-auto">
            <div class="flex flex-wrap items-start justify-between gap-3">
                <PageHeader
                    id="ticketsPageHeader"
                    title="Support Tickets"
                    description="Search tickets by ID, subject, response body, status, priority, or date, or open a new ticket."
                />
                <PrimaryButton
                    v-if="session.permissions?.includes(permission.createTickets)"
                    variant="secondary"
                    size="sm"
                    @click="viewMode = 'create'"
                >
                    New Ticket
                </PrimaryButton>
            </div>

            <StatusMessage
                :errors="errorMessages"
                :successes="successMessages"
                @clear="clearMessages"
            />

            <form @submit.prevent="runSearch(1)" class="flex flex-col space-y-5">
                <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
                    <div>
                        <InputLabel for-id="ticketId" value="Ticket ID" />
                        <TextInput
                            id="ticketId"
                            type="number"
                            min="1"
                            step="1"
                            inputmode="numeric"
                            v-model="searchForm.ticketId"
                            aria-describedby="ticketIdHelp"
                        />
                        <small
                            id="ticketIdHelp"
                            class="block text-xs text-slate-700 dark:text-slate-300 mt-1"
                        >
                            Optional exact ticket number.
                        </small>
                    </div>

                    <div>
                        <InputLabel for-id="ticketDate" value="Created Date" />
                        <TextInput
                            id="ticketDate"
                            type="date"
                            v-model="searchForm.date"
                            aria-describedby="ticketDateHelp"
                        />
                        <small
                            id="ticketDateHelp"
                            class="block text-xs text-slate-700 dark:text-slate-300 mt-1"
                        >
                            Optional single UTC date filter.
                        </small>
                    </div>
                </div>

                <div>
                    <InputLabel for-id="ticketSubject" value="Subject" />
                    <TextInput
                        id="ticketSubject"
                        type="text"
                        maxlength="255"
                        v-model="searchForm.subject"
                        aria-describedby="ticketSubjectHelp"
                        placeholder="Search subject keywords..."
                    />
                    <small
                        id="ticketSubjectHelp"
                        class="block text-xs text-slate-700 dark:text-slate-300 mt-1"
                    >
                        Matches words or phrases via PostgreSQL full-text search.
                    </small>
                </div>

                <div>
                    <InputLabel for-id="ticketBody" value="Response Body" />
                    <TextInput
                        id="ticketBody"
                        type="text"
                        maxlength="255"
                        v-model="searchForm.body"
                        aria-describedby="ticketBodyHelp"
                        placeholder="Search ticket messages and internal notes..."
                    />
                    <small
                        id="ticketBodyHelp"
                        class="block text-xs text-slate-700 dark:text-slate-300 mt-1"
                    >
                        Searches thread messages and notes.
                    </small>
                </div>

                <div class="grid grid-cols-1 sm:grid-cols-3 gap-4">
                    <div>
                        <InputLabel for-id="filterStatus" value="Status" />
                        <select
                            id="filterStatus"
                            v-model="searchForm.statusId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">All Statuses</option>
                            <option v-for="s in meta.statuses" :key="s.id" :value="String(s.id)">
                                {{ s.name }}
                            </option>
                        </select>
                    </div>

                    <div>
                        <InputLabel for-id="filterPriority" value="Priority" />
                        <select
                            id="filterPriority"
                            v-model="searchForm.priorityId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">All Priorities</option>
                            <option v-for="p in meta.priorities" :key="p.id" :value="String(p.id)">
                                {{ p.name }}
                            </option>
                        </select>
                    </div>

                    <div>
                        <InputLabel for-id="filterInbox" value="Inbox" />
                        <select
                            id="filterInbox"
                            v-model="searchForm.inboxId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">All Inboxes</option>
                            <option v-for="ib in meta.inboxes" :key="ib.id" :value="String(ib.id)">
                                {{ ib.name }}
                            </option>
                        </select>
                    </div>
                </div>

                <label
                    for="includeAllThreads"
                    class="flex items-start gap-2.5 text-sm text-slate-800 dark:text-slate-200 cursor-pointer"
                >
                    <input
                        id="includeAllThreads"
                        type="checkbox"
                        v-model="searchForm.includeAllThreads"
                        class="mt-0.5 h-4 w-4 rounded border-slate-300 dark:border-slate-600 cursor-pointer"
                    />
                    <span
                        >Include system events &amp; other threads when searching response
                        body</span
                    >
                </label>

                <PrimaryButton type="submit" class="w-full">Search Tickets</PrimaryButton>
            </form>
        </BaseCard>

        <!-- Create Ticket Form -->
        <BaseCard v-if="viewMode === 'create'" class="max-w-2xl w-full mx-auto">
            <div class="flex flex-wrap items-start justify-between gap-3">
                <PageHeader
                    id="createTicketHeader"
                    title="Create Support Ticket"
                    description="Open a new support ticket with an initial customer message and tags."
                />
                <PrimaryButton variant="secondary" size="sm" @click="backToSearch">
                    Back to Search
                </PrimaryButton>
            </div>

            <StatusMessage
                :errors="errorMessages"
                :successes="successMessages"
                @clear="clearMessages"
            />

            <form @submit.prevent="handleCreateSubmit" class="flex flex-col space-y-5">
                <div>
                    <InputLabel for-id="createSubject" value="Subject" required />
                    <TextInput
                        id="createSubject"
                        v-model="createForm.subject"
                        required
                        maxlength="255"
                        placeholder="Brief summary of the issue"
                    />
                </div>

                <div>
                    <label for="createSite">Where did the issue occur?</label>
                    <select
                        class="block w-full rounded-md border border-slate-400 p-2 dark:bg-slate-900"
                        id="createSite"
                        v-model="createForm.siteLocationId"
                    >
                        <option value="">Select a site</option>
                        <option v-for="site in sites" :key="site.id" :value="String(site.id)">
                            {{ [site.companyName, site.name].filter(Boolean).join(" — ") }}
                        </option>
                    </select>
                </div>
                <div v-if="!isCustomer" class="grid grid-cols-1 sm:grid-cols-3 gap-4">
                    <div>
                        <InputLabel for-id="createCustomerFirst" value="Customer First Name" />
                        <TextInput
                            id="createCustomerFirst"
                            v-model="createForm.customerFirstName"
                        />
                    </div>
                    <div>
                        <InputLabel for-id="createCustomerLast" value="Customer Last Name" />
                        <TextInput id="createCustomerLast" v-model="createForm.customerLastName" />
                    </div>
                    <div>
                        <InputLabel for-id="createCustomerEmail" value="Customer Email" />
                        <TextInput
                            id="createCustomerEmail"
                            type="email"
                            inputmode="email"
                            v-model="createForm.customerEmail"
                        />
                    </div>
                </div>

                <div class="grid grid-cols-1 sm:grid-cols-3 gap-4">
                    <div>
                        <InputLabel for-id="createInbox" value="Inbox" />
                        <select
                            id="createInbox"
                            v-model="createForm.inboxId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">Default (Support)</option>
                            <option v-for="ib in meta.inboxes" :key="ib.id" :value="String(ib.id)">
                                {{ ib.name }}
                            </option>
                        </select>
                    </div>
                    <div>
                        <InputLabel for-id="createPriority" value="Priority" />
                        <select
                            id="createPriority"
                            v-model="createForm.priorityId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">Default (Normal)</option>
                            <option v-for="p in meta.priorities" :key="p.id" :value="String(p.id)">
                                {{ p.name }}
                            </option>
                        </select>
                    </div>
                    <div>
                        <InputLabel for-id="createType" value="Ticket Type" />
                        <select
                            id="createType"
                            v-model="createForm.typeId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option value="">Default (Question)</option>
                            <option v-for="t in meta.types" :key="t.id" :value="String(t.id)">
                                {{ t.name }}
                            </option>
                        </select>
                    </div>
                </div>

                <div>
                    <InputLabel for-id="createTags" value="Tags" />
                    <TextInput
                        id="createTags"
                        v-model="createForm.tagsText"
                        placeholder="hardware, login, billing (comma-separated)"
                    />
                </div>

                <div>
                    <InputLabel for-id="createBody" value="Initial Message" />
                    <textarea
                        id="createBody"
                        v-model="createForm.body"
                        rows="4"
                        placeholder="Describe the request or issue..."
                        class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 placeholder:text-slate-500 shadow-xs focus:border-brand-600 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 dark:placeholder:text-slate-400"
                    ></textarea>
                </div>

                <PrimaryButton type="submit" class="w-full">Create Ticket</PrimaryButton>
            </form>
        </BaseCard>

        <!-- Loading Indicator -->
        <LoadingSpinner v-if="isLoading" message="Loading ticket data..." />

        <!-- Paginated Results List -->
        <div v-if="!isLoading && viewMode === 'list'" class="space-y-4">
            <div class="max-w-5xl w-full mx-auto">
                <StatusMessage
                    :errors="errorMessages"
                    :successes="successMessages"
                    @clear="clearMessages"
                />
            </div>

            <PaginatedList
                :items="tickets"
                :total-count="totalCount"
                :items-per-page="itemsPerPage"
                :current-page="currentPage"
                list-id="ticketList"
                list-title-id="ticketListTitle"
                show-back-to-search
                show-per-page-select
                @page-change="handlePageChange"
                @per-page-change="handlePerPageChange"
                @back-to-search="backToSearch"
            >
                <template #title><span>Select a Ticket</span></template>
                <template #count>{{ totalCount.toLocaleString() }} tickets found</template>
                <template #item="{ item: ticket }">
                    <button
                        type="button"
                        @click="openTicket(ticket.id)"
                        class="w-full text-left py-3 px-4 hover:bg-slate-100 transition cursor-pointer dark:hover:bg-slate-700/60 flex flex-col gap-1 focus:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-brand-600"
                        :aria-label="`View ticket #${ticket.id}: ${ticket.subject}`"
                    >
                        <div class="flex flex-wrap items-center justify-between gap-2">
                            <span class="font-bold text-slate-900 dark:text-slate-100">
                                #{{ ticket.id }} &mdash; {{ ticket.subject }}
                            </span>
                            <span
                                v-if="ticket.statusName"
                                class="inline-block px-2 py-0.5 rounded text-xs font-semibold bg-slate-200 text-slate-900 dark:bg-slate-700 dark:text-slate-100 shrink-0"
                            >
                                {{ ticket.statusName }}
                            </span>
                        </div>
                        <div
                            class="flex flex-wrap items-center gap-x-3 gap-y-0.5 text-sm text-slate-700 dark:text-slate-200"
                        >
                            <span
                                v-if="ticket.companyName || ticket.siteLocationName"
                                class="rounded bg-brand-100 px-2 py-1 text-xs font-semibold text-brand-900 dark:bg-brand-900 dark:text-brand-100"
                                >{{
                                    [ticket.companyName, ticket.siteLocationName]
                                        .filter(Boolean)
                                        .join(" · ")
                                }}</span
                            >
                            <span v-if="ticket.customerName"
                                >Customer: {{ ticket.customerName }}</span
                            >
                            <span v-if="ticket.priorityName"
                                >Priority: {{ ticket.priorityName }}</span
                            >
                            <span v-if="ticket.inboxName">{{ ticket.inboxName }}</span>
                            <span v-if="ticket.createdAt"
                                >Created: {{ formatDateTime(ticket.createdAt) }}</span
                            >
                        </div>
                    </button>
                </template>
            </PaginatedList>
        </div>

        <!-- Ticket Detail View -->
        <div
            v-if="!isLoading && viewMode === 'detail' && selectedTicket"
            class="w-full max-w-5xl mx-auto space-y-6"
        >
            <StatusMessage
                :errors="errorMessages"
                :successes="successMessages"
                @clear="clearMessages"
            />

            <!-- Header Banner -->
            <div
                class="bg-brand-700 dark:bg-brand-800 text-white rounded-lg px-4 py-3 flex flex-col sm:flex-row sm:items-center justify-between gap-3 shadow-sm"
            >
                <div class="min-w-0">
                    <h1 id="ticketDetailHeader" class="text-lg font-semibold wrap-break-word">
                        Ticket #{{ selectedTicket.ticket.id }} &mdash;
                        {{ selectedTicket.ticket.subject }}
                    </h1>
                    <p class="text-sm text-slate-100">
                        <span v-if="selectedTicket.ticket.statusName">{{
                            selectedTicket.ticket.statusName
                        }}</span>
                        <span
                            v-if="
                                selectedTicket.ticket.companyName ||
                                selectedTicket.ticket.siteLocationName
                            "
                            class="rounded bg-brand-100 px-2 py-1 text-xs font-semibold text-brand-900 dark:bg-brand-900 dark:text-brand-100"
                            >{{
                                [
                                    selectedTicket.ticket.companyName,
                                    selectedTicket.ticket.siteLocationName,
                                ]
                                    .filter(Boolean)
                                    .join(" · ")
                            }}</span
                        >
                        <span v-if="selectedTicket.ticket.customerName">
                            &bull; {{ selectedTicket.ticket.customerName }}
                        </span>
                        <span v-if="selectedTicket.ticket.createdAt">
                            &bull; Created {{ formatDateTime(selectedTicket.ticket.createdAt) }}
                        </span>
                    </p>
                </div>

                <div class="flex flex-wrap items-center gap-2 shrink-0">
                    <PrimaryButton
                        v-if="hasSearchList"
                        size="sm"
                        variant="inverse"
                        aria-label="Back to List"
                        @click="backToList"
                    >
                        Back to List
                    </PrimaryButton>
                    <PrimaryButton size="sm" variant="inverse" @click="backToSearch">
                        Back to Search
                    </PrimaryButton>
                    <PrimaryButton
                        v-if="session.permissions?.includes(permission.manageTickets)"
                        size="sm"
                        variant="danger"
                        @click="handleDeleteTicket"
                    >
                        Delete
                    </PrimaryButton>
                </div>
            </div>

            <!-- Metadata & Quick Update Card -->
            <BaseCard as="section" aria-labelledby="ticketDetailsHeading">
                <h2
                    id="ticketDetailsHeading"
                    class="text-base font-bold text-slate-900 dark:text-slate-100"
                >
                    Ticket Details
                </h2>

                <dl class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4 text-sm">
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">Status</dt>
                        <dd class="text-slate-900 dark:text-slate-100">
                            {{ selectedTicket.ticket.statusName || "—" }}
                        </dd>
                    </div>
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">Priority</dt>
                        <dd class="text-slate-900 dark:text-slate-100">
                            {{ selectedTicket.ticket.priorityName || "—" }}
                        </dd>
                    </div>
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">
                            Type / Source
                        </dt>
                        <dd class="text-slate-900 dark:text-slate-100">
                            {{ selectedTicket.ticket.typeName || "—" }}
                            <span v-if="selectedTicket.ticket.sourceName">
                                / {{ selectedTicket.ticket.sourceName }}
                            </span>
                        </dd>
                    </div>
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">Customer</dt>
                        <dd class="text-slate-900 dark:text-slate-100 wrap-break-word">
                            {{ selectedTicket.ticket.customerName || "—" }}
                            <span
                                v-if="
                                    selectedTicket.ticket.customerEmail &&
                                    selectedTicket.ticket.customerEmail !==
                                        selectedTicket.ticket.customerName
                                "
                                class="block text-sm text-slate-700 dark:text-slate-300"
                            >
                                {{ selectedTicket.ticket.customerEmail }}
                            </span>
                        </dd>
                    </div>
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">
                            Assigned Agent
                        </dt>
                        <dd class="text-slate-900 dark:text-slate-100">
                            {{ selectedTicket.ticket.assignedToName || "Unassigned" }}
                        </dd>
                    </div>
                    <div>
                        <dt class="font-semibold text-slate-700 dark:text-slate-300">Inbox</dt>
                        <dd class="text-slate-900 dark:text-slate-100">
                            {{ selectedTicket.ticket.inboxName || "—" }}
                        </dd>
                    </div>
                </dl>

                <div
                    v-if="selectedTicket.tags.length > 0"
                    class="pt-4 border-t border-slate-200 dark:border-slate-700"
                >
                    <span
                        class="text-xs font-semibold uppercase tracking-wider text-slate-700 dark:text-slate-300 mr-2"
                    >
                        Tags:
                    </span>
                    <span
                        v-for="tag in selectedTicket.tags"
                        :key="tag"
                        class="inline-block mr-1.5 mb-1 px-2 py-0.5 rounded bg-slate-200 text-slate-900 dark:bg-slate-700 dark:text-slate-100 text-xs font-medium"
                    >
                        {{ tag }}
                    </span>
                </div>

                <form
                    v-if="
                        session.permissions?.includes(permission.manageTickets) &&
                        (meta.statuses.length > 0 || meta.priorities.length > 0)
                    "
                    @submit.prevent="handleUpdateMeta"
                    class="pt-4 border-t border-slate-200 dark:border-slate-700 grid grid-cols-1 sm:grid-cols-3 gap-3 items-end"
                >
                    <div>
                        <InputLabel for-id="editTicketStatus" value="Update Status" />
                        <select
                            id="editTicketStatus"
                            v-model="editStatusId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option v-for="s in meta.statuses" :key="s.id" :value="String(s.id)">
                                {{ s.name }}
                            </option>
                        </select>
                    </div>
                    <div>
                        <InputLabel for-id="editTicketPriority" value="Update Priority" />
                        <select
                            id="editTicketPriority"
                            v-model="editPriorityId"
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            <option v-for="p in meta.priorities" :key="p.id" :value="String(p.id)">
                                {{ p.name }}
                            </option>
                        </select>
                    </div>
                    <PrimaryButton type="submit" size="sm">Save Changes</PrimaryButton>
                </form>
            </BaseCard>

            <!-- Threads -->
            <BaseCard as="section" aria-labelledby="ticketThreadsHeading">
                <div class="flex flex-wrap items-center justify-between gap-3">
                    <h2
                        id="ticketThreadsHeading"
                        class="text-base font-bold text-slate-900 dark:text-slate-100"
                    >
                        Responses ({{ visibleThreads.length }}
                        <span
                            v-if="!showAllThreads && hiddenThreadCount > 0"
                            class="font-normal text-slate-700 dark:text-slate-300"
                        >
                            of {{ selectedTicket.threads.length }} </span
                        >)
                    </h2>

                    <PrimaryButton
                        v-if="!isCustomer && hiddenThreadCount > 0"
                        size="sm"
                        variant="secondary"
                        :aria-pressed="showAllThreads"
                        @click="showAllThreads = !showAllThreads"
                    >
                        {{
                            showAllThreads
                                ? "Hide System Events & Other"
                                : `Show System Events & Other (${hiddenThreadCount})`
                        }}
                    </PrimaryButton>
                </div>

                <p
                    v-if="visibleThreads.length === 0"
                    class="text-sm text-slate-700 dark:text-slate-300 py-4 text-center"
                >
                    No messages or notes to display for this ticket.
                </p>

                <ol v-else class="space-y-4">
                    <li
                        v-for="thread in visibleThreads"
                        :key="thread.id"
                        class="rounded-lg border p-4 space-y-3"
                        :class="threadCardClass(thread)"
                    >
                        <div class="flex flex-wrap items-start justify-between gap-2 text-sm">
                            <div class="flex flex-wrap items-center gap-2 min-w-0">
                                <span
                                    class="font-bold text-slate-900 dark:text-slate-100 wrap-break-word"
                                >
                                    {{ thread.authorName }}
                                </span>
                                <span
                                    v-if="
                                        thread.authorEmail &&
                                        thread.authorEmail !== thread.authorName
                                    "
                                    class="text-sm text-slate-700 dark:text-slate-300 wrap-break-word"
                                >
                                    &lt;{{ thread.authorEmail }}&gt;
                                </span>
                                <span
                                    class="inline-block px-2 py-0.5 rounded text-xs font-semibold"
                                    :class="authorBadgeClass(thread.authorType)"
                                >
                                    {{ authorBadgeLabel(thread) }}
                                </span>
                                <span
                                    class="inline-block px-2 py-0.5 rounded text-xs font-semibold bg-slate-100 text-slate-900 border border-slate-300 dark:bg-slate-700 dark:text-slate-100 dark:border-slate-600"
                                >
                                    {{ thread.threadTypeName }}
                                </span>
                            </div>
                            <time
                                v-if="thread.createdAt"
                                :datetime="thread.createdAt"
                                class="text-xs text-slate-700 dark:text-slate-300 shrink-0"
                            >
                                {{ formatDateTime(thread.createdAt) }}
                            </time>
                        </div>

                        <!-- eslint-disable vue/no-v-html -- sanitizeTicketHtml uses DOMPurify -->
                        <div
                            v-if="thread.body && thread.body.trim() !== ''"
                            class="ticket-html-body bg-white text-slate-900 rounded border border-slate-200 dark:border-slate-600 p-4 overflow-x-auto wrap-break-word text-sm leading-relaxed"
                            v-html="sanitizeTicketHtml(thread.body)"
                        ></div>
                        <!-- eslint-enable vue/no-v-html -->
                        <p v-else class="text-sm italic text-slate-700 dark:text-slate-300">
                            No message body.
                        </p>

                        <div
                            v-if="thread.attachments.length > 0"
                            class="pt-2 border-t border-slate-200 dark:border-slate-700 text-sm"
                        >
                            <p class="font-semibold text-slate-700 dark:text-slate-300 mb-1">
                                Attachments ({{ thread.attachments.length }})
                            </p>
                            <ul class="flex flex-wrap gap-2">
                                <li
                                    v-for="attachment in thread.attachments"
                                    :key="attachment.id"
                                    class="inline-flex items-center gap-1.5 px-2.5 py-1 rounded border border-slate-300 bg-white text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100"
                                >
                                    <a
                                        v-if="attachment.url"
                                        :href="attachment.url"
                                        target="_blank"
                                        rel="noopener noreferrer"
                                        class="underline hover:text-brand-700 dark:hover:text-brand-200"
                                    >
                                        {{ attachment.name }}
                                    </a>
                                    <span v-else>{{ attachment.name }}</span>
                                    <span
                                        v-if="attachment.size !== null"
                                        class="text-slate-700 dark:text-slate-300"
                                    >
                                        ({{ formatFileSize(attachment.size) }})
                                    </span>
                                </li>
                            </ul>
                        </div>
                    </li>
                </ol>

                <!-- Add Reply / Note Form -->
                <form
                    @submit.prevent="handleReplySubmit"
                    class="pt-4 border-t border-slate-200 dark:border-slate-700 space-y-4"
                >
                    <h3 class="text-sm font-bold text-slate-900 dark:text-slate-100">
                        Add Response or Note
                    </h3>
                    <div class="grid grid-cols-1 sm:grid-cols-2 gap-4">
                        <div v-if="!isCustomer">
                            <InputLabel for-id="replyType" value="Response Type" />
                            <select
                                id="replyType"
                                v-model="replyForm.threadTypeName"
                                class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                            >
                                <option value="Message">Message</option>
                                <option value="Note">Internal Note</option>
                            </select>
                        </div>
                        <div v-if="!isCustomer">
                            <InputLabel for-id="replyStatus" value="Set Status (Optional)" />
                            <select
                                id="replyStatus"
                                v-model="replyForm.statusId"
                                class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                            >
                                <option value="">Keep Current Status</option>
                                <option
                                    v-for="s in meta.statuses"
                                    :key="s.id"
                                    :value="String(s.id)"
                                >
                                    {{ s.name }}
                                </option>
                            </select>
                        </div>
                    </div>
                    <div>
                        <InputLabel for-id="replyBody" value="Message" required />
                        <textarea
                            id="replyBody"
                            v-model="replyForm.body"
                            rows="3"
                            required
                            placeholder="Write a reply or internal note..."
                            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 placeholder:text-slate-500 shadow-xs focus:border-brand-600 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 dark:placeholder:text-slate-400"
                        ></textarea>
                    </div>
                    <PrimaryButton type="submit" size="sm">Post Response</PrimaryButton>
                </form>
            </BaseCard>
        </div>
    </section>
</template>

<style scoped>
.ticket-html-body :deep(a) {
    color: #1d4ed8;
    text-decoration: underline;
}
.ticket-html-body :deep(pre) {
    background-color: #f1f5f9;
    padding: 0.5rem;
    border-radius: 0.25rem;
    overflow-x: auto;
}
</style>

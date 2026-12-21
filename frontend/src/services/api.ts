import type {
    CalendarStatsResponse,
    CreateThreadPayload,
    CreateTicketPayload,
    MetaResponse,
    PaginatedTicketsResponse,
    TicketDetail,
    TicketSearchParams,
    TicketThread,
    UpdateTicketPayload,
} from "../types/tickets";

const csrfHeaderMeta = "csrf-header";
const csrfCookieMeta = "csrf-cookie";

function getMetaContent(name: string, fallback: string): string {
    if (typeof document === "undefined") return fallback;
    const el = document.querySelector(`meta[name="${name}"]`);
    return el?.getAttribute("content") || fallback;
}

function getCookie(name: string): string | null {
    if (typeof document === "undefined") return null;
    const prefix = `${encodeURIComponent(name)}=`;
    const parts = document.cookie.split(";");
    for (const part of parts) {
        const trimmed = part.trim();
        if (trimmed.startsWith(prefix)) {
            return decodeURIComponent(trimmed.slice(prefix.length));
        }
    }
    return null;
}

export async function bootstrapCsrf(): Promise<void> {
    const response = await fetch("/api/csrf", { credentials: "same-origin", cache: "no-store" });
    if (!response.ok) throw new Error("Unable to initialize the session");
    const names: { header: string; cookie: string } = await response.json();
    if (
        typeof names.header !== "string" ||
        !/^X-[A-Za-z0-9-]+$/i.test(names.header) ||
        typeof names.cookie !== "string" ||
        !/^[A-Za-z0-9_-]+$/.test(names.cookie) ||
        !getCookie(names.cookie)
    ) {
        throw new Error("Invalid session bootstrap");
    }
    for (const [name, content] of [
        [csrfHeaderMeta, names.header],
        [csrfCookieMeta, names.cookie],
    ]) {
        const meta =
            document.head.querySelector<HTMLMetaElement>(`meta[name="${name}"]`) ??
            document.createElement("meta");
        meta.name = name;
        meta.content = content;
        if (!meta.isConnected) document.head.appendChild(meta);
    }
}

function csrfHeaders(): Record<string, string> {
    const headerName = getMetaContent(csrfHeaderMeta, "X-XSRF-TOKEN");
    const cookieName = getMetaContent(csrfCookieMeta, "XSRF-TOKEN");
    const token = getCookie(cookieName);
    return token ? { [headerName]: token } : {};
}

export class ApiError extends Error {
    status: number;
    errors: string[];

    constructor(status: number, errors: string[]) {
        super(errors.join(" "));
        this.name = "ApiError";
        this.status = status;
        this.errors = errors;
    }
}

export async function requestJson<T>(url: string, init?: RequestInit): Promise<T> {
    const method = (init?.method || "GET").toUpperCase();
    const needsCsrf = method !== "GET" && method !== "HEAD" && method !== "OPTIONS";

    const headers: Record<string, string> = {
        Accept: "application/json",
        ...(init?.body ? { "Content-Type": "application/json" } : {}),
        ...(needsCsrf ? csrfHeaders() : {}),
        ...(init?.headers as Record<string, string> | undefined),
    };

    const response = await fetch(url, {
        credentials: "same-origin",
        ...init,
        headers,
    });

    if (response.status === 204) {
        return undefined as T;
    }

    let payload: unknown;
    try {
        payload = await response.json();
    } catch {
        payload = null;
    }

    if (!response.ok) {
        const errList =
            payload &&
            typeof payload === "object" &&
            "errors" in payload &&
            Array.isArray((payload as { errors: unknown[] }).errors)
                ? (payload as { errors: unknown[] }).errors.map(String)
                : [`Request failed with status ${response.status}.`];
        throw new ApiError(response.status, errList);
    }

    return payload as T;
}

export async function fetchMeta(): Promise<MetaResponse> {
    return requestJson<MetaResponse>("/api/meta");
}

export async function searchTickets(
    params: TicketSearchParams = {},
): Promise<PaginatedTicketsResponse> {
    const query = new URLSearchParams();
    if (params.siteLocationId) query.set("siteLocationId", params.siteLocationId);
    if (params.companyId) query.set("companyId", params.companyId);
    if (params.ticketId) query.set("ticketId", params.ticketId);
    if (params.subject) query.set("subject", params.subject);
    if (params.body) query.set("body", params.body);
    if (params.statusId) query.set("statusId", params.statusId);
    if (params.priorityId) query.set("priorityId", params.priorityId);
    if (params.inboxId) query.set("inboxId", params.inboxId);
    if (params.date) query.set("date", params.date);
    if (params.includeAllThreads) query.set("includeAllThreads", "true");
    if (params.page) query.set("page", String(params.page));
    if (params.perPage) query.set("perPage", String(params.perPage));

    const qs = query.toString();
    return requestJson<PaginatedTicketsResponse>(`/api/tickets${qs ? `?${qs}` : ""}`);
}

export async function fetchTicketDetail(ticketId: number): Promise<TicketDetail> {
    const res = await requestJson<{ data: TicketDetail }>(`/api/tickets/${ticketId}`);
    return res.data;
}

export async function createTicket(payload: CreateTicketPayload): Promise<TicketDetail> {
    const res = await requestJson<{ data: TicketDetail }>("/api/tickets", {
        method: "POST",
        body: JSON.stringify(payload),
    });
    return res.data;
}

export async function updateTicket(
    ticketId: number,
    payload: UpdateTicketPayload,
): Promise<TicketDetail> {
    const res = await requestJson<{ data: TicketDetail }>(`/api/tickets/${ticketId}`, {
        method: "PATCH",
        body: JSON.stringify(payload),
    });
    return res.data;
}

export async function deleteTicket(ticketId: number): Promise<void> {
    await requestJson<void>(`/api/tickets/${ticketId}`, {
        method: "DELETE",
    });
}

export async function createTicketThread(
    ticketId: number,
    payload: CreateThreadPayload,
): Promise<TicketThread> {
    const res = await requestJson<{ data: TicketThread }>(`/api/tickets/${ticketId}/threads`, {
        method: "POST",
        body: JSON.stringify(payload),
    });
    return res.data;
}

export interface StatsFilters {
    start: string;
    end: string;
    inboxId: string;
    priorityId: string;
    siteLocationId: string;
    companyId: string;
}

interface Counts {
    openTickets: number;
    resolvedTickets: number;
}
interface Distribution {
    label: string;
    count: number;
}
export interface Reports {
    bySiteLocation: (Counts & {
        siteName: string;
        totalTickets: number;
        avgResponseTimeMins: number | null;
        avgResolutionTimeMins: number | null;
    })[];
    byCompany: (Counts & { companyName: string; totalTickets: number })[];
    byAgent: (Counts & {
        agentName: string;
        totalAssigned: number;
        avgResolutionTimeMins: number | null;
    })[];
    byPriority: Distribution[];
    byStatus: Distribution[];
}

export function statsUrl(path: "calendar" | "reports" | "reports/csv", filters: StatsFilters) {
    const query = new URLSearchParams();
    for (const [key, value] of Object.entries(filters)) {
        if (value) query.set(key, value);
    }
    return `/api/stats/${path}?${query}`;
}
export function fetchCalendarStats(filters: StatsFilters) {
    return requestJson<CalendarStatsResponse>(statsUrl("calendar", filters));
}
export function fetchReports(filters: StatsFilters) {
    return requestJson<Reports>(statsUrl("reports", filters));
}

export async function login(email: string, password: string) {
    return requestJson<import("../composables/useAuth").AuthSession>("/api/auth/login", {
        method: "POST",
        body: JSON.stringify({ email, password }),
    });
}

export async function logout() {
    await requestJson<void>("/api/auth/logout", { method: "POST" });
}

export interface SiteLocation {
    id: number;
    companyId: number;
    companyName: string;
    name: string;
}

export async function fetchSites(): Promise<SiteLocation[]> {
    const result = await requestJson<{ items: SiteLocation[] }>("/api/site-locations");
    return result.items;
}

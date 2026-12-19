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

function csrfHeaders(): Record<string, string> {
    const headerName = getMetaContent("csrf-header", "X-XSRF-TOKEN");
    const cookieName = getMetaContent("csrf-cookie", "XSRF-TOKEN");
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

async function requestJson<T>(url: string, init?: RequestInit): Promise<T> {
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

    let payload: unknown = null;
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

export async function fetchCalendarStats(params: {
    start: string;
    end: string;
    inboxId?: string;
    priorityId?: string;
}): Promise<CalendarStatsResponse> {
    const query = new URLSearchParams({
        start: params.start,
        end: params.end,
    });
    if (params.inboxId) query.set("inboxId", params.inboxId);
    if (params.priorityId) query.set("priorityId", params.priorityId);
    return requestJson<CalendarStatsResponse>(`/api/stats/calendar?${query.toString()}`);
}

import { z } from "zod";
import * as schema from "./ticketSchemas";
import type {
    CreateThreadPayload,
    CreateTicketPayload,
    MetaResponse,
    PaginatedTicketsResponse,
    TicketDetail,
    TicketSearchParams,
    TicketThread,
    UpdateTicketPayload,
} from "../types/tickets";

const siteSchema = z.object({
    id: z.number(),
    companyId: z.number(),
    companyName: z.string(),
    name: z.string(),
});
export const sessionSchema = z.object({
    authenticated: z.boolean(),
    impersonating: z.boolean().optional(),
    permissions: z.string().array().optional(),
    roles: z.object({ id: z.number(), code: z.string(), name: z.string() }).array().optional(),
    user: z
        .object({
            id: z.number().optional(),
            name: z.string().optional(),
            email: z.string().optional(),
            roleCode: z.string().nullish(),
        })
        .optional(),
});
const counts = { openTickets: z.number(), resolvedTickets: z.number() };
const reportsSchema = z.object({
    bySiteLocation: z
        .object({
            ...counts,
            siteName: z.string(),
            totalTickets: z.number(),
            avgResponseTimeMins: z.number().nullable(),
            avgResolutionTimeMins: z.number().nullable(),
        })
        .array(),
    byCompany: z.object({ ...counts, companyName: z.string(), totalTickets: z.number() }).array(),
    byAgent: z
        .object({
            ...counts,
            agentName: z.string(),
            totalAssigned: z.number(),
            avgResolutionTimeMins: z.number().nullable(),
        })
        .array(),
    byPriority: z.object({ label: z.string(), count: z.number() }).array(),
    byStatus: z.object({ label: z.string(), count: z.number() }).array(),
});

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
    const names: unknown = await response.json();
    if (
        !names ||
        typeof names !== "object" ||
        !("header" in names) ||
        !("cookie" in names) ||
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

export async function requestJson<T>(
    url: string,
    init: RequestInit | undefined,
    decoder: z.ZodType<T>,
): Promise<T>;
export async function requestJson(url: string, init?: RequestInit): Promise<unknown>;
export async function requestJson<T>(
    url: string,
    init?: RequestInit,
    decoder?: z.ZodType<T>,
): Promise<T | unknown> {
    const method = (init?.method || "GET").toUpperCase();
    const needsCsrf = method !== "GET" && method !== "HEAD" && method !== "OPTIONS";

    const headers = new Headers(init?.headers);
    if (!headers.has("Accept")) headers.set("Accept", "application/json");
    if (init?.body && !headers.has("Content-Type")) headers.set("Content-Type", "application/json");
    if (needsCsrf)
        for (const [key, value] of Object.entries(csrfHeaders())) headers.set(key, value);

    const response = await fetch(url, {
        credentials: "same-origin",
        ...init,
        headers,
    });

    if (response.status === 204) {
        if (decoder) return decoder.parse(undefined);
        return undefined;
    }

    let payload: unknown;
    try {
        payload = await response.json();
    } catch {
        payload = null;
    }

    if (!response.ok) {
        const errors = z.object({ errors: z.string().array() }).safeParse(payload);
        const errList = errors.success
            ? errors.data.errors
            : [`Request failed with status ${response.status}.`];
        throw new ApiError(response.status, errList);
    }

    return decoder ? decoder.parse(payload) : payload;
}

export async function fetchMeta(): Promise<MetaResponse> {
    return requestJson("/api/meta", undefined, schema.MetaResponseSchema);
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
    return requestJson(
        `/api/tickets${qs ? `?${qs}` : ""}`,
        undefined,
        schema.PaginatedTicketsResponseSchema,
    );
}

export async function fetchTicketDetail(ticketId: number): Promise<TicketDetail> {
    const res = await requestJson(
        `/api/tickets/${ticketId}`,
        undefined,
        z.object({ data: schema.TicketDetailSchema }),
    );
    return res.data;
}

export async function createTicket(payload: CreateTicketPayload): Promise<TicketDetail> {
    const res = await requestJson(
        "/api/tickets",
        {
            method: "POST",
            body: JSON.stringify(payload),
        },
        z.object({ data: schema.TicketDetailSchema }),
    );
    return res.data;
}

export async function updateTicket(
    ticketId: number,
    payload: UpdateTicketPayload,
): Promise<TicketDetail> {
    const res = await requestJson(
        `/api/tickets/${ticketId}`,
        {
            method: "PATCH",
            body: JSON.stringify(payload),
        },
        z.object({ data: schema.TicketDetailSchema }),
    );
    return res.data;
}

export async function deleteTicket(ticketId: number): Promise<void> {
    await requestJson(`/api/tickets/${ticketId}`, {
        method: "DELETE",
    });
}

export async function createTicketThread(
    ticketId: number,
    payload: CreateThreadPayload,
): Promise<TicketThread> {
    const res = await requestJson(
        `/api/tickets/${ticketId}/threads`,
        {
            method: "POST",
            body: JSON.stringify(payload),
        },
        z.object({ data: schema.TicketThreadSchema }),
    );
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
    for (const key of [
        "start",
        "end",
        "inboxId",
        "priorityId",
        "siteLocationId",
        "companyId",
    ] as const) {
        const value = filters[key];
        if (value) query.set(key, value);
    }
    return `/api/stats/${path}?${query}`;
}
export function fetchCalendarStats(filters: StatsFilters) {
    return requestJson(
        statsUrl("calendar", filters),
        undefined,
        schema.CalendarStatsResponseSchema,
    );
}
export function fetchReports(filters: StatsFilters) {
    return requestJson(statsUrl("reports", filters), undefined, reportsSchema);
}

export async function login(email: string, password: string) {
    return requestJson(
        "/api/auth/login",
        {
            method: "POST",
            body: JSON.stringify({ email, password }),
        },
        sessionSchema,
    );
}

export async function logout() {
    await requestJson("/api/auth/logout", { method: "POST" });
}

export interface SiteLocation {
    id: number;
    companyId: number;
    companyName: string;
    name: string;
}

export async function fetchSites(): Promise<SiteLocation[]> {
    const result = await requestJson(
        "/api/site-locations",
        undefined,
        z.object({ items: siteSchema.array() }),
    );
    return result.items;
}

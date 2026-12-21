import { requestJson } from "./api";
export interface Choice {
    id: number;
    name: string;
    company: number;
    currency?: string;
    life?: number;
    residual?: number;
    actions?: string[];
}
export interface Options {
    companies: Choice[];
    sites: Choice[];
    users: Choice[];
    categories: Choice[];
}
export interface Asset {
    id: number;
    tag: string;
    name: string;
    company: number;
    companyName: string;
    site: number;
    siteName: string;
    user: number | null;
    holder: string | null;
    category: number;
    pending: boolean;
    destination: number | null;
    actions: string[];
}
export interface History {
    months?: { date: string; original: number | null; updated: number | null }[];
    book?: number;
    currency?: string;
    depreciation?: number;
    items: {
        date: string;
        recorded: string;
        action: string;
        actor: string;
        site: string;
        user: string;
        note: string;
        amount?: number;
        currency?: string;
        life?: number;
        residual?: number;
    }[];
}
export const today = () => new Date().toISOString().slice(0, 10);
export const currencyScale = (currency = "USD") =>
    10 **
    (new Intl.NumberFormat("en", {
        style: "currency",
        currency: currency || "USD",
    }).resolvedOptions().maximumFractionDigits ?? 2);
export const money = (amount: number | null | undefined, code?: string) =>
    amount == null
        ? "—"
        : new Intl.NumberFormat(undefined, {
              style: "currency",
              currency: code || "USD",
              currencyDisplay: "code",
          }).format(amount / currencyScale(code));
export const assets = (q: string, page: number, pending: boolean, transfer?: string) =>
    requestJson<{ items: Asset[]; total: number }>(
        "/api/assets?" +
            new URLSearchParams({
                q,
                page: String(page),
                ...(pending ? { pending: "1" } : {}),
                ...(transfer ? { transfer } : {}),
            }),
    );
export function save<T>(url: string, data: unknown, method = "POST") {
    return requestJson<T>(url, { method, body: JSON.stringify(data) });
}

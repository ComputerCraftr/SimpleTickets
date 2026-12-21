import { requestJson } from "./api";
import type { ZodType } from "zod";
import { assetPage } from "./inventoryContracts";
export const today = () => new Date().toISOString().slice(0, 10);
export const currencyScale = (currency: string | null | undefined = "USD") =>
    10 **
    (new Intl.NumberFormat("en", {
        style: "currency",
        currency: currency || "USD",
    }).resolvedOptions().maximumFractionDigits ?? 2);
export const money = (amount: number | null | undefined, code?: string | null) =>
    amount == null
        ? "—"
        : new Intl.NumberFormat(undefined, {
              style: "currency",
              currency: code || "USD",
              currencyDisplay: "code",
          }).format(amount / currencyScale(code));
export const assets = (q: string, page: number, pending: boolean, transfer?: string) =>
    requestJson(
        "/api/assets?" +
            new URLSearchParams({
                q,
                page: String(page),
                ...(pending ? { pending: "1" } : {}),
                ...(transfer ? { transfer } : {}),
            }),
        undefined,
        assetPage,
    );
export function save<T>(url: string, data: unknown, schema: ZodType<T>, method = "POST") {
    return requestJson(url, { method, body: JSON.stringify(data) }, schema);
}

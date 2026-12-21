import { z } from "zod";
const id = z.int().positive();
const count = z.int().nonnegative();
const currency = z.string().regex(/^[A-Z]{3}$/);
const day = z.iso.date();
const recorded = z.iso.datetime({ offset: true });
const choice = z.object({ id, name: z.string() });
const scoped = choice.extend({ company: id });
const actions = z.array(z.string().min(1));
const terms = { life: count, residual: count };
export const optionsSchema = z.object({
    companies: choice.extend({ currency: currency.nullable() }).array().max(50),
    sites: scoped.extend({ actions }).array().max(50),
    users: scoped.array().max(50),
    categories: scoped
        .extend({ life: count.optional(), residual: count.optional() })
        .array()
        .max(50),
});
export const assetSchema = scoped.extend({
    tag: z.string(),
    companyName: z.string(),
    site: id,
    siteName: z.string(),
    user: id.nullable(),
    holder: z.string().nullable(),
    category: id,
    pending: z.boolean(),
    destination: id.nullable(),
    actions,
});
export const assetPage = z
    .object({ items: assetSchema.array().max(50), total: count })
    .refine((p) => p.items.length <= p.total);
export const historySchema = z.object({
    months: z
        .array(z.object({ date: day, original: count.nullable(), updated: count.nullable() }))
        .optional(),
    book: count.nullish(),
    depreciation: count.nullish(),
    currency: currency.nullish(),
    opening: count.nullish(),
    items: z.array(
        z.object({
            role: z.string().nullable(),
            date: day,
            recorded,
            action: z.string(),
            actor: z.string(),
            site: z.string(),
            user: z.string().nullable(),
            note: z.string(),
            amount: count.nullish(),
            currency: currency.nullish(),
            life: count.nullish(),
            residual: count.nullish(),
        }),
    ),
});
export const assetSaved = z.object({ id });
export const settingsSaved = z.object({ saved: z.literal(true) });
export const bulkResult = z.object({
    preview: z.array(
        z.object({
            id,
            before: count.nullable(),
            after: count.nullable(),
            skip: z.boolean(),
            revision: count,
            date: day,
            ...terms,
        }),
    ),
});
export type Options = z.infer<typeof optionsSchema>;
export type Asset = z.infer<typeof assetSchema>;
export type History = z.infer<typeof historySchema>;
export type Preview = z.infer<typeof bulkResult>["preview"];
const amount = count.nullable();
const figures = z.object({
    cost: amount,
    opening: amount,
    period: amount,
    accumulated: amount,
    adjustments: amount,
    closing: amount,
    residual: amount,
});
const common = z.object({
    original: figures,
    updated: figures,
    difference: z.int(),
    count: id,
    currency: currency.or(z.literal("")),
});
const summary = common.extend({
    pending: count,
    originalPending: count,
    groupName: z.string(),
    company: id.optional(),
    site: id.optional(),
    category: id.optional(),
    user: count.optional(),
    id: id.optional(),
});
const detail = common.extend({
    pending: z.boolean(),
    originalPending: z.boolean(),
    id,
    company: id,
    site: id,
    category: id,
    user: id.nullable(),
    tag: z.string(),
    name: z.string(),
    history: z.boolean(),
    late: recorded.array(),
    start: day,
    end: day,
});
export const dimensions = ["company", "site", "category", "user", "id"] as const;
export type Dimension = (typeof dimensions)[number];
export type Summary = z.infer<typeof summary>;
export type ReportRow = Summary | z.infer<typeof detail>;
export const reportPageSize = 20;
export function reportPage(group: Dimension, drillDown: boolean) {
    const row = drillDown ? detail : summary.refine((r) => r[group] !== undefined);
    return z
        .object({
            snapshot: z.string().min(1),
            total: count,
            items: z.array(row).max(reportPageSize),
        })
        .refine((p) => p.items.length <= p.total);
}

import { z } from "zod";
export const TicketStatusItemSchema = z.object({
    id: z.number(),
    code: z.string(),
    name: z.string(),
    displayOrder: z.number(),
    color: z.string(),
    state: z.string(),
});
export const TicketPriorityItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    displayOrder: z.number(),
    color: z.string(),
});
export const TicketTypeItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    displayOrder: z.number(),
    state: z.string(),
});
export const SimpleLookupItemSchema = z.object({ id: z.number(), name: z.string() });
export const ThreadTypeItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    isDefaultVisible: z.boolean(),
});
export const AgentItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    email: z.union([z.string(), z.null()]),
    roleCode: z.union([z.string(), z.null()]),
});
export const CustomerItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    firstName: z.union([z.string(), z.null()]),
    lastName: z.union([z.string(), z.null()]),
    email: z.union([z.string(), z.null()]),
    jobTitle: z.union([z.string(), z.null()]),
    companyId: z.union([z.number(), z.null()]),
});
export const CompanyItemSchema = z.object({
    id: z.number(),
    name: z.string(),
    email: z.union([z.string(), z.null()]),
    industry: z.union([z.string(), z.null()]),
    website: z.union([z.string(), z.null()]),
});
export const MetaResponseSchema = z.object({
    siteLocations: z
        .object({
            id: z.number(),
            name: z.string(),
            companyId: z.number(),
            companyName: z.union([z.string(), z.null()]).optional(),
        })
        .array()
        .optional(),
    statuses: TicketStatusItemSchema.array(),
    priorities: TicketPriorityItemSchema.array(),
    types: TicketTypeItemSchema.array(),
    sources: SimpleLookupItemSchema.array(),
    inboxes: SimpleLookupItemSchema.array(),
    threadTypes: ThreadTypeItemSchema.array(),
    agents: AgentItemSchema.array(),
    customers: CustomerItemSchema.array(),
    companies: CompanyItemSchema.array(),
});
export const TicketSummarySchema = z.object({
    requesterId: z.union([z.number(), z.null()]),
    siteLocationId: z.union([z.number(), z.null()]),
    siteLocationName: z.union([z.string(), z.null()]),
    siteLocationCode: z.union([z.string(), z.null()]),
    siteAddressSummary: z.union([z.string(), z.null()]),
    companyId: z.union([z.number(), z.null()]),
    companyName: z.union([z.string(), z.null()]),
    id: z.number(),
    subject: z.string(),
    createdAt: z.string(),
    updatedAt: z.string(),
    customerId: z.union([z.number(), z.null()]),
    customerName: z.union([z.string(), z.null()]),
    customerEmail: z.union([z.string(), z.null()]),
    assignedToId: z.union([z.number(), z.null()]),
    assignedToName: z.union([z.string(), z.null()]),
    statusId: z.union([z.number(), z.null()]),
    statusCode: z.union([z.string(), z.null()]),
    statusName: z.union([z.string(), z.null()]),
    statusColor: z.union([z.string(), z.null()]),
    priorityId: z.union([z.number(), z.null()]),
    priorityName: z.union([z.string(), z.null()]),
    priorityColor: z.union([z.string(), z.null()]),
    inboxId: z.union([z.number(), z.null()]),
    inboxName: z.union([z.string(), z.null()]),
});
export const TicketAttachmentSchema = z.object({
    id: z.number(),
    name: z.string(),
    url: z.union([z.string(), z.null()]),
    size: z.union([z.number(), z.null()]),
});
export const TicketThreadSchema = z.object({
    id: z.number(),
    threadTypeId: z.union([z.number(), z.null()]),
    threadTypeName: z.string(),
    isDefaultVisible: z.boolean(),
    authorType: z.union([
        z.literal("customer"),
        z.literal("agent"),
        z.literal("unknown"),
        z.literal("system"),
    ]),
    authorName: z.string(),
    authorEmail: z.union([z.string(), z.null()]),
    authorRole: z.union([z.string(), z.null()]),
    body: z.string(),
    createdAt: z.string(),
    updatedAt: z.string(),
    statusName: z.union([z.string(), z.null()]),
    assignedToName: z.union([z.string(), z.null()]),
    attachments: TicketAttachmentSchema.array(),
});
export const TicketDetailSchema = z.object({
    ticket: TicketSummarySchema.and(
        z.object({
            mergedToTicketID: z.union([z.number(), z.null()]),
            typeId: z.union([z.number(), z.null()]),
            typeName: z.union([z.string(), z.null()]),
            sourceId: z.union([z.number(), z.null()]),
            sourceName: z.union([z.string(), z.null()]),
            responseTimeMins: z.union([z.number(), z.null()]),
            resolutionTimeMins: z.union([z.number(), z.null()]),
        }),
    ),
    tags: z.string().array(),
    threads: TicketThreadSchema.array(),
});
export const PaginatedTicketsResponseSchema = z.object({
    count: z.number(),
    page: z.number(),
    perPage: z.number(),
    items: TicketSummarySchema.array(),
});
export const CalendarDayStatSchema = z.object({
    date: z.string(),
    totalCreated: z.number(),
    openCount: z.number(),
    resolvedCount: z.number(),
    highPriorityCount: z.number(),
    avgResponseTimeMins: z.union([z.number(), z.null()]),
    avgResolutionTimeMins: z.union([z.number(), z.null()]),
});
export const CalendarSummarySchema = z.object({
    totalTickets: z.number(),
    openTickets: z.number(),
    resolvedTickets: z.number(),
    highPriorityTickets: z.number(),
    avgResponseTimeMins: z.union([z.number(), z.null()]),
    avgResolutionTimeMins: z.union([z.number(), z.null()]),
    busiestDate: z.union([z.string(), z.null()]),
    busiestDayCount: z.number(),
});
export const CalendarStatsResponseSchema = z.object({
    startDate: z.string(),
    endDate: z.string(),
    summary: CalendarSummarySchema,
    days: CalendarDayStatSchema.array(),
});
export const TicketSearchParamsSchema = z.object({
    siteLocationId: z.string().optional(),
    companyId: z.string().optional(),
    ticketId: z.string().optional(),
    subject: z.string().optional(),
    body: z.string().optional(),
    statusId: z.string().optional(),
    priorityId: z.string().optional(),
    inboxId: z.string().optional(),
    date: z.string().optional(),
    includeAllThreads: z.boolean().optional(),
    page: z.number().optional(),
    perPage: z.number().optional(),
});
export const CreateTicketPayloadSchema = z.object({
    siteLocationId: z.number().optional(),
    subject: z.string(),
    body: z.string().optional(),
    customerId: z.union([z.number(), z.null()]).optional(),
    customerFirstName: z.string().optional(),
    customerLastName: z.string().optional(),
    customerEmail: z.string().optional(),
    inboxId: z.union([z.number(), z.null()]).optional(),
    priorityId: z.union([z.number(), z.null()]).optional(),
    statusId: z.union([z.number(), z.null()]).optional(),
    typeId: z.union([z.number(), z.null()]).optional(),
    sourceId: z.union([z.number(), z.null()]).optional(),
    assignedToId: z.union([z.number(), z.null()]).optional(),
    tags: z.string().array().optional(),
});
export const UpdateTicketPayloadSchema = z.object({
    subject: z.string().optional(),
    statusId: z.union([z.number(), z.null()]).optional(),
    priorityId: z.union([z.number(), z.null()]).optional(),
    typeId: z.union([z.number(), z.null()]).optional(),
    inboxId: z.union([z.number(), z.null()]).optional(),
    assignedToId: z.union([z.number(), z.null()]).optional(),
    tags: z.string().array().optional(),
});
export const CreateThreadPayloadSchema = z.object({
    body: z.string(),
    threadTypeName: z.string().optional(),
    statusId: z.union([z.number(), z.null()]).optional(),
    assignedToId: z.union([z.number(), z.null()]).optional(),
});

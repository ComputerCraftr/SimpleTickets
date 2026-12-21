export interface TicketStatusItem {
    id: number;
    code: string;
    name: string;
    displayOrder: number;
    color: string;
    state: string;
}

export interface TicketPriorityItem {
    id: number;
    name: string;
    displayOrder: number;
    color: string;
}

export interface TicketTypeItem {
    id: number;
    name: string;
    displayOrder: number;
    state: string;
}

export interface SimpleLookupItem {
    id: number;
    name: string;
}

export interface ThreadTypeItem {
    id: number;
    name: string;
    isDefaultVisible: boolean;
}

export interface AgentItem {
    id: number;
    name: string;
    email: string | null;
    roleCode: string | null;
}

export interface CustomerItem {
    id: number;
    name: string;
    firstName: string | null;
    lastName: string | null;
    email: string | null;
    jobTitle: string | null;
    companyId: number | null;
}

export interface CompanyItem {
    id: number;
    name: string;
    email: string | null;
    industry: string | null;
    website: string | null;
}

export interface MetaResponse {
    siteLocations?: { id: number; name: string; companyId: number; companyName?: string | null }[];
    statuses: TicketStatusItem[];
    priorities: TicketPriorityItem[];
    types: TicketTypeItem[];
    sources: SimpleLookupItem[];
    inboxes: SimpleLookupItem[];
    threadTypes: ThreadTypeItem[];
    agents: AgentItem[];
    customers: CustomerItem[];
    companies: CompanyItem[];
}

export interface TicketSummary {
    requesterId: number | null;
    siteLocationId: number | null;
    siteLocationName: string | null;
    siteLocationCode: string | null;
    siteAddressSummary: string | null;
    companyId: number | null;
    companyName: string | null;
    id: number;
    subject: string;
    createdAt: string;
    updatedAt: string;
    customerId: number | null;
    customerName: string | null;
    customerEmail: string | null;
    assignedToId: number | null;
    assignedToName: string | null;
    statusId: number | null;
    statusCode: string | null;
    statusName: string | null;
    statusColor: string | null;
    priorityId: number | null;
    priorityName: string | null;
    priorityColor: string | null;
    inboxId: number | null;
    inboxName: string | null;
}

export interface TicketAttachment {
    id: number;
    name: string;
    url: string | null;
    size: number | null;
}

export interface TicketThread {
    id: number;
    threadTypeId: number | null;
    threadTypeName: string;
    isDefaultVisible: boolean;
    authorType: "customer" | "agent" | "unknown" | "system";
    authorName: string;
    authorEmail: string | null;
    authorRole: string | null;
    body: string;
    createdAt: string;
    updatedAt: string;
    statusName: string | null;
    assignedToName: string | null;
    attachments: TicketAttachment[];
}

export interface TicketDetail {
    ticket: TicketSummary & {
        mergedToTicketID: number | null;
        typeId: number | null;
        typeName: string | null;
        sourceId: number | null;
        sourceName: string | null;
        responseTimeMins: number | null;
        resolutionTimeMins: number | null;
    };
    tags: string[];
    threads: TicketThread[];
}

export interface PaginatedTicketsResponse {
    count: number;
    page: number;
    perPage: number;
    items: TicketSummary[];
}

export interface CalendarDayStat {
    date: string;
    totalCreated: number;
    openCount: number;
    resolvedCount: number;
    highPriorityCount: number;
    avgResponseTimeMins: number | null;
    avgResolutionTimeMins: number | null;
}

export interface CalendarSummary {
    totalTickets: number;
    openTickets: number;
    resolvedTickets: number;
    highPriorityTickets: number;
    avgResponseTimeMins: number | null;
    avgResolutionTimeMins: number | null;
    busiestDate: string | null;
    busiestDayCount: number;
}

export interface CalendarStatsResponse {
    startDate: string;
    endDate: string;
    summary: CalendarSummary;
    days: CalendarDayStat[];
}

export interface TicketSearchParams {
    siteLocationId?: string;
    companyId?: string;
    ticketId?: string;
    subject?: string;
    body?: string;
    statusId?: string;
    priorityId?: string;
    inboxId?: string;
    date?: string;
    includeAllThreads?: boolean;
    page?: number;
    perPage?: number;
}

export interface CreateTicketPayload {
    siteLocationId?: number;
    subject: string;
    body?: string;
    customerId?: number | null;
    customerFirstName?: string;
    customerLastName?: string;
    customerEmail?: string;
    inboxId?: number | null;
    priorityId?: number | null;
    statusId?: number | null;
    typeId?: number | null;
    sourceId?: number | null;
    assignedToId?: number | null;
    tags?: string[];
}

export interface UpdateTicketPayload {
    subject?: string;
    statusId?: number | null;
    priorityId?: number | null;
    typeId?: number | null;
    inboxId?: number | null;
    assignedToId?: number | null;
    tags?: string[];
}

export interface CreateThreadPayload {
    body: string;
    threadTypeName?: string;
    statusId?: number | null;
    assignedToId?: number | null;
}

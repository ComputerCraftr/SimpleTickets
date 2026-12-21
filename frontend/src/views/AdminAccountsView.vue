<script setup lang="ts">
import { z } from "zod";
import { permission, auditPermissions, minimumPasswordLength } from "../access";
import { computed, onMounted, ref } from "vue";
import { useRouter } from "vue-router";
import { requestJson, sessionSchema } from "../services/api";
import { useAuth } from "../composables/useAuth";

type User = z.infer<typeof userSchema>;
type Role = z.infer<typeof roleSchema>;
type Permission = z.infer<typeof permissionSchema>;
type AuditLog = z.infer<typeof logSchema>;
const users = ref<User[]>([]);
const membershipHistorySchema = z.object({
    items: z.array(
        z.object({
            role: z.string(),
            grantedAt: z.iso.datetime({ offset: true }),
            revokedAt: z.iso.datetime({ offset: true }).nullable(),
            imported: z.boolean(),
        }),
    ),
    more: z.boolean(),
});
const historyUser = ref<number>();
const historyStart = ref("");
const historyEnd = ref("");
const historyPage = ref(0);
const membershipHistory = ref<z.infer<typeof membershipHistorySchema>>();
const historyError = ref("");
let historyGeneration = 0;
async function loadMembershipHistory(id: number, page = 0) {
    const generation = ++historyGeneration;
    historyUser.value = id;
    historyError.value = "";
    membershipHistory.value = undefined;
    const query = new URLSearchParams({ page: String(page) });
    if (historyStart.value) query.set("start", historyStart.value);
    if (historyEnd.value) query.set("end", historyEnd.value);
    try {
        const result = await requestJson(
            `/api/admin/users/${id}/memberships?${query}`,
            undefined,
            membershipHistorySchema,
        );
        if (generation !== historyGeneration) return;
        membershipHistory.value = result;
        historyPage.value = page;
    } catch (e) {
        if (generation === historyGeneration)
            historyError.value = e instanceof Error ? e.message : "Unable to load role history";
    }
}
const roles = ref<Role[]>([]);
const permissions = ref<Permission[]>([]);
const logs = ref<AuditLog[]>([]);
type Address = z.infer<typeof addressSchema>;
const extraFields = [
    ["line2", "Suite or unit"],
    ["state", "State or region"],
    ["postalCode", "Postal code"],
    ["country", "Country"],
    ["timezone", "Time zone"],
] as const;
type Company = z.infer<typeof companySchema>;
type Site = z.infer<typeof siteSchema>;
const addressSchema = z.object({
    line1: z.string(),
    city: z.string(),
    line2: z.string().nullish(),
    state: z.string().nullish(),
    postalCode: z.string().nullish(),
    country: z.string().nullish(),
    timezone: z.string().nullish(),
});
const companySchema = z.object({
    id: z.number(),
    name: z.string(),
    primaryAddress: addressSchema.nullish(),
});
const siteSchema = z.object({
    id: z.number(),
    companyId: z.number(),
    companyName: z
        .string()
        .nullable()
        .transform((v) => v ?? ""),
    name: z.string(),
    code: z.string(),
    isActive: z.boolean(),
    isPrimaryOffice: z.boolean(),
    address: addressSchema.nullish(),
});
const userSchema = z.object({
    id: z.number(),
    name: z.string(),
    firstName: z.string(),
    lastName: z.string(),
    email: z.string(),
    roleIds: z.number().array(),
    companyId: z.number().nullable(),
    phone: z.string().nullable(),
    jobTitle: z.string().nullable(),
    siteLocations: z.object({ id: z.number(), isPrimary: z.boolean() }).array(),
    roleName: z
        .string()
        .nullable()
        .transform((v) => v ?? ""),
    isActive: z.boolean(),
});
const roleSchema = z.object({
    id: z.number(),
    name: z.string(),
    scope: z
        .string()
        .nullable()
        .transform((v) => v ?? ""),
    permissionCodes: z.string().array(),
});
const permissionSchema = z.object({ code: z.string(), name: z.string() });
const logSchema = z.object({
    id: z.number(),
    actorName: z
        .string()
        .nullable()
        .transform((v) => v ?? ""),
    targetName: z
        .string()
        .nullable()
        .transform((v) => v ?? ""),
    reason: z.string().nullable(),
    startedAt: z.string(),
    endedAt: z.string().nullable(),
});
const userPasswords = ref<Record<number, string>>({});
const selectedSites = ref<Record<number, number[]>>({});
const primarySites = ref<Record<number, number | null>>({});
const companies = ref<Company[]>([]);
const sites = ref<Site[]>([]);
const companyName = ref("");
const siteCompanyId = ref("");
const siteName = ref("");
const siteCode = ref("");
const branch = ref<Partial<Address>>({});
const siteLine1 = ref("");
const siteCity = ref("");
const sitePrimary = ref(false);
const office = ref<Partial<Address>>({});
const addressLine1 = ref("");
const addressCity = ref("");
const firstName = ref("");
const lastName = ref("");
const email = ref("");
const password = ref("");
const roleIds = ref<number[]>([]);
const createCompanyId = ref<number | null>(null);
const createSiteIds = ref<number[]>([]);
const createPrimarySiteId = ref<number | null>(null);
const createJobTitle = ref("");
const createPhone = ref("");
const impersonationReason = ref("");
const error = ref("");
const { session } = useAuth();
const router = useRouter();
const tabs = computed(() =>
    [
        { id: "accounts", name: "Accounts", permissions: [permission.manageAccounts] },
        { id: "roles", name: "Roles and permissions", permissions: [permission.manageAccounts] },
        { id: "sites", name: "Companies and sites", permissions: [permission.manageSites] },
        {
            id: "audit",
            name: "Impersonation log",
            permissions: auditPermissions,
        },
    ].filter((tab) => tab.permissions.some((code) => session.value.permissions?.includes(code))),
);
const selected = ref(tabs.value[0]?.id);
function moveTab(event: KeyboardEvent, index: number) {
    const count = tabs.value.length;
    const to: Record<string, number> = {
        ArrowRight: (index + 1) % count,
        ArrowLeft: (index + count - 1) % count,
        Home: 0,
        End: count - 1,
    };
    if (!Object.hasOwn(to, event.key)) return;
    event.preventDefault();
    selected.value = tabs.value[to[event.key]].id;
    document.getElementById("tab-" + selected.value)?.focus();
}

async function load() {
    error.value = "";
    try {
        const grants = session.value.permissions ?? [];
        const manageSites = grants.includes(permission.manageSites);
        const manageAccounts = grants.includes(permission.manageAccounts);
        if (manageSites || manageAccounts) {
            companies.value = (
                await requestJson(
                    "/api/companies",
                    undefined,
                    z.object({ items: companySchema.array() }),
                )
            ).items;
            const sitesUrl = manageSites ? "/api/admin/site-locations" : "/api/site-locations";
            sites.value = (
                await requestJson(sitesUrl, undefined, z.object({ items: siteSchema.array() }))
            ).items;
        }
        if (grants.some((p) => auditPermissions.includes(p))) {
            logs.value = (
                await requestJson(
                    "/api/admin/impersonation-logs",
                    undefined,
                    z.object({ items: logSchema.array() }),
                )
            ).items;
        }
        if (!manageAccounts) return;
        users.value = (
            await requestJson(
                "/api/admin/users",
                undefined,
                z.object({ items: userSchema.array() }),
            )
        ).items;
        for (const user of users.value) {
            selectedSites.value[user.id] = user.siteLocations.map((site) => site.id);
            primarySites.value[user.id] =
                user.siteLocations.find((site) => site.isPrimary)?.id ?? null;
        }
        const result = await requestJson(
            "/api/admin/roles",
            undefined,
            z.object({ roles: roleSchema.array(), permissions: permissionSchema.array() }),
        );
        roles.value = result.roles;
        permissions.value = result.permissions;
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to load accounts.";
    }
}
async function saveCompany(company: Company) {
    try {
        await requestJson(
            `/api/admin/companies/${company.id}`,
            {
                method: "PATCH",
                body: JSON.stringify({
                    name: company.name,
                    primaryAddress: company.primaryAddress || undefined,
                }),
            },
            z.object({ data: companySchema }),
        );
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to update company.";
    }
}
async function saveSite(site: Site) {
    try {
        await requestJson(
            `/api/admin/site-locations/${site.id}`,
            {
                method: "PATCH",
                body: JSON.stringify({
                    name: site.name,
                    code: site.code,
                    companyId: site.companyId,
                    isActive: site.isActive,
                    isPrimaryOffice: site.isPrimaryOffice,
                    address: site.address || undefined,
                }),
            },
            z.object({ data: siteSchema }),
        );
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to update site.";
    }
}
async function createCompany() {
    try {
        await requestJson(
            "/api/companies",
            {
                method: "POST",
                body: JSON.stringify({
                    name: companyName.value,
                    primaryAddress:
                        addressLine1.value && addressCity.value
                            ? {
                                  ...office.value,
                                  line1: addressLine1.value,
                                  city: addressCity.value,
                              }
                            : undefined,
                }),
            },
            z.object({ data: companySchema }),
        );
        office.value = {};
        companyName.value = addressLine1.value = addressCity.value = "";
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to create company.";
    }
}
async function createSite() {
    try {
        await requestJson(
            "/api/admin/site-locations",
            {
                method: "POST",
                body: JSON.stringify({
                    companyId: Number(siteCompanyId.value),
                    code: siteCode.value,
                    name: siteName.value,
                    isPrimaryOffice: sitePrimary.value,
                    address:
                        siteLine1.value && siteCity.value
                            ? { ...branch.value, line1: siteLine1.value, city: siteCity.value }
                            : undefined,
                }),
            },
            z.object({ data: siteSchema }),
        );
        branch.value = {};
        siteName.value = siteCode.value = siteLine1.value = siteCity.value = "";
        sitePrimary.value = false;
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to create site.";
    }
}
async function create() {
    error.value = "";
    try {
        await requestJson(
            "/api/admin/users",
            {
                method: "POST",
                body: JSON.stringify({
                    firstName: firstName.value,
                    lastName: lastName.value,
                    email: email.value,
                    password: password.value,
                    roleIds: roleIds.value,
                    companyId: createCompanyId.value,
                    siteLocationIds: createSiteIds.value,
                    primarySiteLocationId:
                        createPrimarySiteId.value &&
                        createSiteIds.value.includes(createPrimarySiteId.value)
                            ? createPrimarySiteId.value
                            : undefined,
                    jobTitle: createJobTitle.value || undefined,
                    phone: createPhone.value || undefined,
                }),
            },
            z.object({ data: userSchema }),
        );
        createCompanyId.value = createPrimarySiteId.value = null;
        createSiteIds.value = [];
        createJobTitle.value = createPhone.value = "";
        roleIds.value = [];
        firstName.value = lastName.value = email.value = password.value = "";
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to create account.";
    }
}
async function saveUser(user: User) {
    error.value = "";
    try {
        await requestJson(
            `/api/admin/users/${user.id}`,
            {
                method: "PATCH",
                body: JSON.stringify({
                    firstName: user.firstName,
                    lastName: user.lastName,
                    email: user.email,
                    roleIds: user.roleIds,
                    companyId: user.companyId,
                    phone: user.phone,
                    jobTitle: user.jobTitle,
                    siteLocationIds: selectedSites.value[user.id] ?? [],
                    primarySiteLocationId: selectedSites.value[user.id]?.find(
                        (id) => id === primarySites.value[user.id],
                    ),
                    password: userPasswords.value[user.id] || undefined,
                    isActive: user.isActive,
                }),
            },
            z.object({ data: userSchema }),
        );
        userPasswords.value[user.id] = "";
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to save account.";
    }
}
async function impersonate(id: number) {
    error.value = "";
    try {
        await requestJson(
            "/api/admin/impersonate",
            {
                method: "POST",
                body: JSON.stringify({
                    targetUserId: id,
                    reason: impersonationReason.value || undefined,
                }),
            },
            sessionSchema,
        );
        await router.push("/tickets");
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to impersonate account.";
    }
}
async function saveRole(role: Role) {
    error.value = "";
    try {
        await requestJson(
            `/api/admin/roles/${role.id}/permissions`,
            {
                method: "PATCH",
                body: JSON.stringify({ scope: role.scope, permissionCodes: role.permissionCodes }),
            },
            z.object({ data: roleSchema.omit({ scope: true }) }),
        );
        await load();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to save permissions.";
    }
}
onMounted(load);
</script>

<template>
    <div class="admin-console">
        <h1 class="text-2xl font-bold">Account administration</h1>
        <div
            role="tablist"
            aria-label="Administration sections"
            class="my-6 flex flex-wrap gap-2 border-b border-slate-300 dark:border-slate-700"
        >
            <button
                v-for="(tab, index) in tabs"
                :key="tab.id"
                :id="'tab-' + tab.id"
                type="button"
                role="tab"
                :aria-controls="'panel-' + tab.id"
                :aria-selected="selected === tab.id"
                :tabindex="selected === tab.id ? 0 : -1"
                @keydown="moveTab($event, index)"
                @click="selected = tab.id"
            >
                {{ tab.name }}
            </button>
        </div>
        <p v-if="error" role="alert">{{ error }}</p>
        <section
            role="tabpanel"
            tabindex="0"
            id="panel-sites"
            aria-labelledby="tab-sites"
            v-show="selected === 'sites'"
            v-if="session.permissions?.includes(permission.manageSites)"
        >
            <h2 class="text-xl font-semibold">Companies and sites</h2>
            <form @submit.prevent="createCompany">
                <label>Company name <input v-model="companyName" required /></label>
                <label
                    >Office street <input v-model="addressLine1" :required="Boolean(addressCity)"
                /></label>
                <label
                    >Office city <input v-model="addressCity" :required="Boolean(addressLine1)"
                /></label>
                <template v-if="addressLine1 || addressCity">
                    <label v-for="[key, label] in extraFields" :key="key"
                        >{{ label }}<input v-model="office[key]" /></label></template
                ><button type="submit">Create company</button>
            </form>
            <form @submit.prevent="createSite">
                <label
                    >Company
                    <select v-model="siteCompanyId" required>
                        <option value="">Select</option>
                        <option
                            v-for="company in companies"
                            :key="company.id"
                            :value="String(company.id)"
                        >
                            {{ company.name }}
                        </option>
                    </select></label
                >
                <label>Site code <input v-model="siteCode" required /></label>
                <label>Site name <input v-model="siteName" required /></label>
                <label>Street <input v-model="siteLine1" :required="Boolean(siteCity)" /></label>
                <label>City <input v-model="siteCity" :required="Boolean(siteLine1)" /></label>
                <label><input v-model="sitePrimary" type="checkbox" /> Primary office</label>
                <template v-if="siteLine1 || siteCity">
                    <label v-for="[key, label] in extraFields" :key="key"
                        >{{ label }}<input v-model="branch[key]" /></label></template
                ><button type="submit">Create site</button>
            </form>
            <h3>Existing companies</h3>
            <form
                v-for="company in companies"
                :key="company.id"
                @submit.prevent="saveCompany(company)"
            >
                <label>Company name <input v-model="company.name" required /></label>
                <button
                    v-if="!company.primaryAddress"
                    type="button"
                    @click="company.primaryAddress = { line1: '', city: '' }"
                >
                    Add office address
                </button>
                <label v-if="company.primaryAddress"
                    >Office street <input v-model="company.primaryAddress.line1" required
                /></label>
                <label v-if="company.primaryAddress"
                    >Office city <input v-model="company.primaryAddress.city" required
                /></label>
                <template v-if="company.primaryAddress">
                    <label v-for="[field, label] in extraFields" :key="field"
                        >{{ label
                        }}<input v-model="company.primaryAddress[field]" /></label></template
                ><button type="submit">Save company</button>
            </form>
            <h3>Existing sites</h3>
            <form v-for="site in sites" :key="site.id" @submit.prevent="saveSite(site)">
                <label>Site code <input v-model="site.code" required /></label>
                <label>Site name <input v-model="site.name" required /></label>
                <label
                    >Company
                    <select v-model="site.companyId">
                        <option v-for="company in companies" :key="company.id" :value="company.id">
                            {{ company.name }}
                        </option>
                    </select></label
                >
                <label><input v-model="site.isActive" type="checkbox" /> Active</label>
                <label
                    ><input v-model="site.isPrimaryOffice" type="checkbox" /> Primary office</label
                >
                <button
                    v-if="!site.address"
                    type="button"
                    @click="site.address = { line1: '', city: '' }"
                >
                    Add site address
                </button>
                <label v-if="site.address"
                    >Street <input v-model="site.address.line1" required
                /></label>
                <label v-if="site.address"
                    >City <input v-model="site.address.city" required
                /></label>
                <template v-if="site.address">
                    <label v-for="[field, label] in extraFields" :key="field"
                        >{{ label }}<input v-model="site.address[field]" /></label></template
                ><button type="submit">Save site</button>
            </form>
        </section>
        <div
            role="tabpanel"
            tabindex="0"
            id="panel-accounts"
            aria-labelledby="tab-accounts"
            v-show="selected === 'accounts'"
            v-if="session.permissions?.includes(permission.manageAccounts)"
        >
            <form class="my-4" @submit.prevent="create">
                <h2 class="text-xl font-semibold">Create account</h2>
                <label>First name <input v-model="firstName" required /></label>
                <label>Last name <input v-model="lastName" required /></label>
                <label>Email <input v-model="email" type="email" required /></label>
                <label
                    >Password
                    <input
                        v-model="password"
                        type="password"
                        :minlength="minimumPasswordLength"
                        required
                        autocomplete="new-password"
                /></label>
                <label
                    >Roles
                    <select v-model="roleIds" multiple required>
                        <option v-for="role in roles" :key="role.id" :value="role.id">
                            {{ role.name }}
                        </option>
                    </select></label
                >
                <label
                    >Company
                    <select v-model="createCompanyId">
                        <option :value="null">None</option>
                        <option v-for="company in companies" :key="company.id" :value="company.id">
                            {{ company.name }}
                        </option>
                    </select></label
                >
                <label>Job title <input v-model="createJobTitle" /></label>
                <label>Phone <input v-model="createPhone" type="tel" /></label>
                <label
                    >Sites
                    <select v-model="createSiteIds" multiple>
                        <option
                            v-for="site in sites.filter((s) => s.isActive !== false)"
                            :key="site.id"
                            :value="site.id"
                        >
                            {{ site.companyName }} — {{ site.name }}
                        </option>
                    </select></label
                >
                <label
                    >Primary site
                    <select v-model="createPrimarySiteId">
                        <option :value="null">None</option>
                        <option
                            v-for="site in sites.filter((s) => createSiteIds.includes(s.id))"
                            :key="site.id"
                            :value="site.id"
                        >
                            {{ site.companyName }} — {{ site.name }}
                        </option>
                    </select></label
                >
                <button type="submit">Create account</button>
            </form>
            <h2 class="text-xl font-semibold">Accounts</h2>
            <label v-if="session.permissions?.includes(permission.impersonateAccounts)"
                >Impersonation reason (optional) <input v-model="impersonationReason"
            /></label>
            <ul>
                <li v-for="user in users" :key="user.id">
                    <button
                        type="button"
                        @click="
                            historyStart = '';
                            historyEnd = '';
                            loadMembershipHistory(user.id);
                        "
                    >
                        Role history for {{ user.name }}
                    </button>
                    <section
                        v-if="historyUser === user.id"
                        :aria-label="`Role history for ${user.name}`"
                    >
                        <form @submit.prevent="loadMembershipHistory(user.id)">
                            <label>Roles from <input type="date" v-model="historyStart" /></label>
                            <label>Roles through <input type="date" v-model="historyEnd" /></label>
                            <button>Filter roles</button>
                        </form>
                        <p v-if="historyError" role="alert">{{ historyError }}</p>
                        <ul>
                            <li v-for="(entry, index) in membershipHistory?.items" :key="index">
                                {{ entry.role }} ·
                                {{
                                    entry.imported ? "Start before import unknown" : entry.grantedAt
                                }}
                                · {{ entry.revokedAt || "Current" }}
                            </li>
                        </ul>
                        <button
                            v-if="historyPage > 0"
                            @click="loadMembershipHistory(user.id, historyPage - 1)"
                        >
                            Previous roles
                        </button>
                        <button
                            v-if="membershipHistory?.more"
                            @click="loadMembershipHistory(user.id, historyPage + 1)"
                        >
                            Next roles
                        </button>
                    </section>
                    <form @submit.prevent="saveUser(user)">
                        <fieldset>
                            <legend>{{ user.name }}</legend>
                            <label>First name <input v-model="user.firstName" required /></label>
                            <label>Last name <input v-model="user.lastName" required /></label>
                            <label
                                >Email <input v-model="user.email" type="email" required
                            /></label>
                            <label
                                >Roles
                                <select v-model="user.roleIds" multiple required>
                                    <option v-for="role in roles" :key="role.id" :value="role.id">
                                        {{ role.name }}
                                    </option>
                                </select></label
                            >
                            <label
                                >Company
                                <select v-model="user.companyId">
                                    <option :value="null">None</option>
                                    <option
                                        v-for="company in companies"
                                        :key="company.id"
                                        :value="company.id"
                                    >
                                        {{ company.name }}
                                    </option>
                                </select></label
                            >
                            <label>Job title <input v-model="user.jobTitle" /></label>
                            <label>Phone <input v-model="user.phone" type="tel" /></label>
                            <label
                                >Sites
                                <select v-model="selectedSites[user.id]" multiple>
                                    <option
                                        v-for="site in sites.filter((s) => s.isActive !== false)"
                                        :key="site.id"
                                        :value="site.id"
                                    >
                                        {{ site.companyName }} — {{ site.name }}
                                    </option>
                                </select></label
                            >
                            <label
                                >Primary site
                                <select v-model="primarySites[user.id]">
                                    <option :value="null">None</option>
                                    <option
                                        v-for="site in sites.filter((s) =>
                                            selectedSites[user.id]?.includes(s.id),
                                        )"
                                        :key="site.id"
                                        :value="site.id"
                                    >
                                        {{ site.companyName }} — {{ site.name }}
                                    </option>
                                </select></label
                            >
                            <label
                                >New password
                                <input
                                    v-model="userPasswords[user.id]"
                                    type="password"
                                    :minlength="minimumPasswordLength"
                                    autocomplete="new-password"
                            /></label>
                            <label><input v-model="user.isActive" type="checkbox" /> Active</label>
                            <button type="submit">Save account</button>
                        </fieldset>
                    </form>
                    <button
                        v-if="
                            session.permissions?.includes(permission.impersonateAccounts) &&
                            user.isActive &&
                            user.id !== session.user?.id &&
                            !session.impersonating
                        "
                        type="button"
                        @click="impersonate(user.id)"
                    >
                        Impersonate
                    </button>
                </li>
            </ul>
        </div>
        <div
            role="tabpanel"
            tabindex="0"
            id="panel-roles"
            aria-labelledby="tab-roles"
            v-show="selected === 'roles'"
            v-if="session.permissions?.includes(permission.manageAccounts)"
        >
            <h2 class="text-xl font-semibold">Roles and permissions</h2>
            <form
                v-for="role in roles"
                :key="role.id"
                class="my-4"
                @submit.prevent="saveRole(role)"
            >
                <fieldset>
                    <legend>{{ role.name }}</legend>
                    <label
                        >Inventory scope<select v-model="role.scope">
                            <option value="personal">Assigned to me</option>
                            <option value="sites">Assigned sites</option>
                            <option value="company">Company</option>
                            <option value="all">All companies</option>
                        </select></label
                    >
                    <label v-for="permission in permissions" :key="permission.code" class="block">
                        <input
                            v-model="role.permissionCodes"
                            type="checkbox"
                            :value="permission.code"
                        />
                        {{ permission.name }}
                    </label>
                </fieldset>
                <button type="submit">Save {{ role.name }} permissions</button>
            </form>
        </div>
        <div
            role="tabpanel"
            tabindex="0"
            id="panel-audit"
            aria-labelledby="tab-audit"
            v-show="selected === 'audit'"
            v-if="session.permissions?.some((p) => auditPermissions.includes(p))"
        >
            <h2 class="mt-6 text-xl font-semibold">Impersonation audit log</h2>
            <ul>
                <li v-for="log in logs" :key="log.id">
                    {{ log.actorName }} → {{ log.targetName }}, {{ log.startedAt }} to
                    {{ log.endedAt || "active" }} <span v-if="log.reason">— {{ log.reason }}</span>
                </li>
            </ul>
        </div>
    </div>
</template>

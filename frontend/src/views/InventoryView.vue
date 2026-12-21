<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { useAuth } from "../composables/useAuth";
import { requestJson } from "../services/api";
import { assets, save, today, money, currencyScale } from "../services/inventory";
import {
    optionsSchema,
    assetSchema,
    historySchema,
    assetSaved,
    settingsSaved,
    bulkResult,
    type Preview,
    type Options,
    type Asset,
    type History,
} from "../services/inventoryContracts";
import DepreciationReport from "../components/DepreciationReport.vue";
const { session } = useAuth();
const has = (p: string) => session.value.permissions?.includes("inventory." + p);
const options = ref<Options>({ sites: [], users: [], companies: [], categories: [] });
const tab = ref("Register"),
    error = ref(""),
    message = ref(""),
    busy = ref(false);
const q = ref(""),
    page = ref(0),
    rows = ref<Asset[]>([]),
    total = ref(0);
const selected = ref<Asset>(),
    history = ref<History>(),
    company = ref<number>(),
    category = ref<number>();
const current = computed(() => options.value.companies.find((c) => c.id === company.value));
const categories = computed(() =>
    options.value.categories.filter((c) => c.company === company.value),
);
const sites = computed(() => options.value.sites.filter((c) => c.company === company.value));
const users = computed(() => options.value.users.filter((c) => c.company === company.value));
const companySearch = ref(""),
    siteSearch = ref(""),
    userSearch = ref(""),
    categorySearch = ref("");
let lookupController: AbortController | undefined;
let lookupTimer: ReturnType<typeof setTimeout> | undefined;
let lookupGeneration = 0;
async function lookup() {
    lookupController?.abort();
    const controller = new AbortController();
    lookupController = controller;
    const generation = ++lookupGeneration;
    const params = new URLSearchParams();
    if (company.value) params.set("company", String(company.value));
    for (const [key, value] of Object.entries({
        companySearch: companySearch.value,
        siteSearch: siteSearch.value,
        userSearch: userSearch.value,
        categorySearch: categorySearch.value,
    })) {
        if (value.trim()) params.set(key, value.trim());
    }
    try {
        const data = await requestJson(
            "/api/inventory?" + params,
            {
                signal: controller.signal,
            },
            optionsSchema,
        );
        if (generation !== lookupGeneration) return;
        options.value = data;
        company.value ??= data.companies[0]?.id;
    } catch (e) {
        if (generation === lookupGeneration && !controller.signal.aborted)
            error.value = e instanceof Error ? e.message : "Unable to load inventory choices";
    }
}
watch([company, companySearch, siteSearch, userSearch, categorySearch], () => {
    lookupController?.abort();
    lookupGeneration++;
    clearTimeout(lookupTimer);
    lookupTimer = setTimeout(() => {
        void lookup();
    }, 250);
});
onBeforeUnmount(() => {
    clearTimeout(lookupTimer);
    lookupController?.abort();
    lookupGeneration++;
});
const editable = (action: string) => selected.value?.actions.includes(action);
const tabs = computed(() => [
    "Register",
    ...(has("register") ? ["Add asset"] : []),
    ...(has("transfer") ? ["Incoming", "Outgoing"] : []),
    ...(has("value") ? ["Finance queue"] : []),
    ...(has("categories") || has("settings") || has("currency") ? ["Settings"] : []),
    ...(has("report") ? ["Reports"] : []),
]);
const uid = ref<number | null>(null),
    dest = ref<number>(),
    note = ref(""),
    name = ref(""),
    tag = ref(""),
    code = ref("");
const date = ref(today()),
    reason = ref(""),
    amount = ref<number>(),
    life = ref<number>(),
    residual = ref<number>();
const ids = ref(""),
    preview = ref<Preview>([]);
const unit = computed(() => currencyScale(current.value?.currency));
const minor = (n?: number) => (typeof n === "number" ? Math.round(n * unit.value) : undefined);
const terms = () => ({ life: life.value || undefined, residual: minor(residual.value) });
watch([ids, category, life, residual, company, date], () => (preview.value = []));
watch(
    company,
    () => {
        category.value = undefined;
        dest.value = undefined;
        uid.value = null;
    },
    { flush: "sync" },
);
watch(category, () => {
    if (tab.value !== "Settings") return;
    const cat = categories.value.find((c) => c.id === category.value);
    life.value = cat?.life || undefined;
    residual.value = cat?.residual == null ? undefined : cat.residual / unit.value;
});
async function attempt(fn: () => Promise<void>) {
    if (busy.value) return;
    busy.value = true;
    error.value = "";
    message.value = "";
    try {
        await fn();
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to update inventory";
    } finally {
        busy.value = false;
    }
}
async function search() {
    if (["Reports", "Settings", "Add asset"].includes(tab.value)) {
        rows.value = [];
        total.value = 0;
        return;
    }
    const data = await assets(
        q.value,
        page.value,
        tab.value === "Finance queue",
        ["Incoming", "Outgoing"].includes(tab.value) ? tab.value.toLowerCase() : undefined,
    );
    rows.value = data.items;
    total.value = data.total;
}
async function refresh() {
    await lookup();
    await search();
}
function reset() {
    selected.value = undefined;
    history.value = undefined;
    category.value = undefined;
    uid.value = null;
    dest.value = undefined;
    name.value = "";
    reason.value = "";
    note.value = "";
    tag.value = "";
    date.value = today();
    amount.value = undefined;
    life.value = undefined;
    residual.value = undefined;
    preview.value = [];
}
function switchTab(t: string) {
    reset();
    page.value = 0;
    q.value = "";
    tab.value = t;
    attempt(search);
}
const hasDamage = ref(false);
const historyStart = ref("");
const historyEnd = ref("");
async function filterHistory() {
    if (!selected.value) return;
    const query = new URLSearchParams();
    if (historyStart.value) query.set("start", historyStart.value);
    if (historyEnd.value) query.set("end", historyEnd.value);
    history.value = await requestJson(
        `/api/assets/${selected.value.id}/history?${query}`,
        undefined,
        historySchema,
    );
}
async function open(id: number) {
    const asset = await requestJson("/api/assets/" + id, undefined, assetSchema);
    const log = asset.actions.includes("view")
        ? await requestJson("/api/assets/" + id + "/history", undefined, historySchema)
        : undefined;
    reset();
    company.value = asset.company;
    await lookup();
    selected.value = asset;
    historyStart.value = "";
    historyEnd.value = "";
    history.value = log;
    hasDamage.value = log?.items.some((event) => event.action === "damage") ?? false;
    name.value = asset.name;
    uid.value = asset.user;
}
function change(action: string) {
    attempt(async () => {
        const a = selected.value!;
        await save(
            "/api/assets/" + a.id,
            {
                action,
                user: uid.value,
                site: dest.value,
                destination: a.destination,
                name: name.value,
                note: action === "approve" ? reason.value : note.value,
                date: action === "approve" && !editable("backdate") ? undefined : date.value,
                amount: minor(amount.value),
                ...terms(),
            },
            assetSaved,
            "PATCH",
        );
        reset();
        await search();
        if (!["accept", "transfer", "assign"].includes(action)) await open(a.id);
        message.value = "Asset updated";
    });
}
function settings(action: string) {
    attempt(async () => {
        const payload = {
            company: company.value,
            action,
            category: category.value,
            currency: code.value,
            name: name.value,
            ...terms(),
            date: date.value,
            ids: ids.value
                .split(",")
                .filter((x) => x.trim())
                .map(Number),
            preview: preview.value,
        };
        if (action === "preview" || action === "bulk") {
            const data = await save("/api/inventory", payload, bulkResult);
            if (action === "preview") {
                preview.value = data.preview;
                return;
            }
        } else {
            await save("/api/inventory", payload, settingsSaved);
        }
        await refresh();
        preview.value = [];
        message.value = "Settings saved";
    });
}
function add() {
    attempt(async () => {
        const { id } = await save(
            "/api/assets",
            {
                site: dest.value,
                name: name.value,
                category: category.value,
                tag: tag.value,
                user: uid.value,
            },
            assetSaved,
        );
        tab.value = "Register";
        await search();
        await open(id);
        message.value = "Registered asset #" + id;
    });
}
onMounted(() => attempt(refresh));
</script>
<template>
    <section class="admin-console mx-auto max-w-6xl p-4">
        <h1>Inventory</h1>
        <nav aria-label="Inventory" class="flex flex-wrap gap-2 my-4">
            <button
                v-for="t in tabs"
                :key="t"
                :aria-pressed="tab === t"
                :disabled="busy"
                @click="switchTab(t)"
            >
                {{ t }}
            </button>
        </nav>
        <p role="alert" v-if="error">{{ error }}</p>
        <p role="status">{{ message }}</p>
        <DepreciationReport
            v-if="tab === 'Reports'"
            v-show="!selected"
            :options="options"
            :can-export="!!has('export')"
            @open="(id) => attempt(() => open(id))"
        />
        <div v-if="!selected">
            <label v-if="['Settings', 'Add asset'].includes(tab)"
                >Find company<input v-model="companySearch" type="search" maxlength="100"
            /></label>
            <label v-if="['Settings', 'Add asset'].includes(tab)"
                >Company<select v-model="company">
                    <option v-for="c in options.companies" :key="c.id" :value="c.id">
                        {{ c.name }} {{ c.currency }}
                    </option>
                </select></label
            >
            <template v-if="tab === 'Settings'">
                <form
                    v-if="has('currency') && !current?.currency"
                    @submit.prevent="settings('currency')"
                >
                    <label
                        >Company currency (permanent)<input
                            v-model="code"
                            required
                            pattern="[A-Za-z]{3}"
                            placeholder="USD" /></label
                    ><button>Set currency</button>
                </form>
                <form v-if="has('categories')" @submit.prevent="settings('categories')">
                    <label>New category<input v-model="name" required /></label
                    ><button>Add category</button>
                </form>
                <form v-if="has('settings')" @submit.prevent="settings('settings')">
                    <h2>Defaults for new assets</h2>
                    <label
                        >Find category<input v-model="categorySearch" type="search" maxlength="100"
                    /></label>
                    <label
                        >Category<select required v-model="category">
                            <option v-for="c in categories" :value="c.id" :key="c.id">
                                {{ c.name }}
                            </option>
                        </select></label
                    >
                    <label
                        >Useful life in days<input type="number" required min="1" v-model="life"
                    /></label>
                    <label
                        >Residual value {{ current?.currency
                        }}<input
                            type="number"
                            min="0"
                            required
                            :step="1 / unit"
                            v-model="residual" /></label
                    ><button>Save defaults</button>
                    <fieldset v-if="has('bulk')">
                        <legend>Apply to existing assets</legend>
                        <label
                            >Effective date<input
                                v-model="date"
                                type="date"
                                :min="today()"
                                required
                        /></label>
                        <label>Asset IDs separated by commas<input v-model="ids" /></label
                        ><button type="button" @click="settings('preview')">Preview changes</button>
                        <p v-for="row in preview" :key="row.id">
                            #{{ row.id }}
                            {{
                                row.skip
                                    ? "Skipped"
                                    : money(row.before, current?.currency) +
                                      " → " +
                                      money(row.after, current?.currency)
                            }}
                        </p>
                        <button v-if="preview.length" type="button" @click="settings('bulk')">
                            Apply reviewed changes
                        </button>
                    </fieldset>
                </form>
            </template>
            <form v-else-if="tab === 'Add asset'" @submit.prevent="add">
                <label>Asset tag<input required v-model="tag" /></label
                ><label>Name<input required v-model="name" /></label>
                <label
                    >Find category<input v-model="categorySearch" type="search" maxlength="100"
                /></label>
                <label
                    >Category<select required v-model="category">
                        <option v-for="c in categories" :value="c.id" :key="c.id">
                            {{ c.name }}
                        </option>
                    </select></label
                >
                <label>Find site<input v-model="siteSearch" type="search" maxlength="100" /></label>
                <label
                    >Site<select v-model="dest" required>
                        <option
                            v-for="s in sites.filter((s) => s.actions?.includes('register'))"
                            :key="s.id"
                            :value="s.id"
                        >
                            {{ s.name }}
                        </option>
                    </select></label
                >
                <label v-if="has('assign')"
                    >Find user<input v-model="userSearch" type="search" maxlength="100"
                /></label>
                <label v-if="has('assign')"
                    >Assigned user<select v-model="uid">
                        <option :value="null">Unassigned</option>
                        <option v-for="u in users" :key="u.id" :value="u.id">{{ u.name }}</option>
                    </select></label
                >
                <button>Register asset</button>
            </form>
            <template v-else-if="tab !== 'Reports'">
                <form
                    @submit.prevent="
                        page = 0;
                        attempt(search);
                    "
                >
                    <label>Asset ID, tag or name<input v-model="q" type="search" /></label
                    ><button>Search</button><span>{{ total }} assets</span>
                </form>
                <ul>
                    <li
                        class="flex flex-wrap gap-3 items-center justify-between"
                        v-for="a in rows"
                        :key="a.id"
                    >
                        <button @click="attempt(() => open(a.id))">
                            #{{ a.id }} · {{ a.tag }} · {{ a.name }}</button
                        ><span
                            >{{ a.companyName }} / {{ a.siteName }} ·
                            {{ a.holder || "Unassigned" }}</span
                        >
                        <span v-if="a.pending">Pending Finance</span
                        ><span v-if="a.destination">Awaiting receipt</span>
                    </li>
                </ul>
                <button
                    v-if="page"
                    @click="
                        page--;
                        attempt(search);
                    "
                >
                    Previous</button
                ><button
                    v-if="(page + 1) * 50 < total"
                    @click="
                        page++;
                        attempt(search);
                    "
                >
                    Next
                </button>
            </template>
        </div>
        <article v-else>
            <button @click="reset">Back to {{ tab }}</button>
            <h2 class="text-xl font-bold mt-4">
                #{{ selected.id }} · {{ selected.tag }} · {{ selected.name }}
            </h2>
            <p>
                {{ selected.companyName }} / {{ selected.siteName }} ·
                {{ selected.holder || "Unassigned" }} ·
                {{ selected.pending ? "Pending Finance" : "Valued" }}
            </p>
            <p v-if="selected.destination">
                Awaiting receipt at {{ sites.find((s) => s.id === selected?.destination)?.name }}
            </p>
            <button v-if="editable('accept')" @click="change('accept')">Confirm receipt</button>
            <form v-if="editable('edit')" @submit.prevent="change('edit')">
                <label>Asset name<input v-model="name" required /></label><button>Rename</button>
            </form>
            <form
                v-if="!selected.destination && (editable('assign') || editable('transfer'))"
                @submit.prevent="change(dest ? 'transfer' : 'assign')"
            >
                <label v-if="editable('transfer')"
                    >Find site<input v-model="siteSearch" type="search" maxlength="100"
                /></label>
                <label v-if="editable('transfer')"
                    >Destination<select v-model="dest">
                        <option :value="undefined">Keep current site</option>
                        <option
                            v-for="s in sites.filter((s) => s.id !== selected?.site)"
                            :key="s.id"
                            :value="s.id"
                        >
                            {{ s.name }}
                        </option>
                    </select></label
                >
                <label>Find user<input v-model="userSearch" type="search" maxlength="100" /></label>
                <label
                    >User after change<select v-model="uid">
                        <option :value="null">Unassigned</option>
                        <option
                            v-if="selected?.user && !users.some((u) => u.id === selected?.user)"
                            :value="selected.user"
                        >
                            {{ selected.holder }}
                        </option>
                        <option v-for="u in users" :key="u.id" :value="u.id">{{ u.name }}</option>
                    </select></label
                >
                <button :disabled="!dest && !editable('assign')">
                    {{
                        dest
                            ? sites.find((s) => s.id === dest)?.actions?.includes("transfer")
                                ? "Complete transfer"
                                : "Request transfer"
                            : "Save assignment"
                    }}
                </button>
            </form>
            <form v-if="editable('damage')" @submit.prevent="change('damage')">
                <label>Damage description<input v-model="note" required /></label
                ><button>Record damage</button>
            </form>
            <form
                v-if="selected.pending ? editable('value') : editable('settings')"
                @submit.prevent="change(selected?.pending ? 'value' : 'settings')"
            >
                <h2>
                    {{ selected.pending ? "Financial registration" : "Individual override" }} ·
                    {{ current?.currency }}
                </h2>
                <template v-if="selected.pending"
                    ><label
                        >In service<input
                            type="date"
                            :max="today()"
                            required
                            v-model="date" /></label
                    ><label
                        >Acquisition cost<input
                            type="number"
                            :step="1 / unit"
                            min="0"
                            required
                            v-model="amount" /></label
                ></template>
                <template v-if="editable('settings')"
                    ><label
                        >Useful life in days<input
                            :required="!selected.pending"
                            type="number"
                            min="1"
                            v-model="life"
                            placeholder="Category default" /></label
                    ><label
                        >Residual value<input
                            :required="!selected.pending"
                            type="number"
                            min="0"
                            :step="1 / unit"
                            v-model="residual"
                            placeholder="Category default" /></label
                ></template>
                <button>Save financial details</button>
            </form>
            <form
                v-if="!selected.pending && editable('approve') && hasDamage"
                @submit.prevent="change('approve')"
            >
                <label
                    >Damage reduction {{ current?.currency
                    }}<input
                        type="number"
                        v-model="amount"
                        :min="1 / unit"
                        :step="1 / unit"
                        required /></label
                ><label>Reason<input required v-model="reason" /></label
                ><label v-if="editable('backdate')"
                    >Effective date<input
                        type="date"
                        required
                        :max="today()"
                        v-model="date" /></label
                ><button>Approve reduction</button>
            </form>
            <template v-if="history"
                ><h3>Asset history</h3>
                <form @submit.prevent="attempt(filterHistory)">
                    <label>History from <input type="date" v-model="historyStart" /></label>
                    <label>History through <input type="date" v-model="historyEnd" /></label>
                    <button>Filter history</button>
                </form>
                <p v-if="history.opening != null">
                    Opening value {{ money(history.opening, history.currency) }}
                </p>
                <p v-if="history.book != null">
                    Book value {{ money(history.book, history.currency) }} · Accumulated
                    depreciation {{ money(history.depreciation, history.currency) }}
                </p>
                <details v-if="history.months?.length">
                    <summary>Monthly book values</summary>
                    <table class="w-full text-left">
                        <thead>
                            <tr>
                                <th>Through</th>
                                <th>Original</th>
                                <th>Updated</th>
                            </tr>
                        </thead>
                        <tbody>
                            <tr v-for="m in history.months" :key="m.date">
                                <td>{{ m.date }}</td>
                                <td>{{ money(m.original, history.currency) }}</td>
                                <td>{{ money(m.updated, history.currency) }}</td>
                            </tr>
                        </tbody>
                    </table>
                </details>
                <ol>
                    <li v-for="(e, i) in history.items" :key="i">
                        <strong>{{ e.date }} · {{ e.action }}</strong> · {{ e.actor }} ·
                        {{ e.site }} · {{ e.user || "Unassigned" }}
                        <span>· {{ e.role ?? "Role unknown" }}</span>
                        <span v-if="e.amount != null">{{ money(e.amount, e.currency) }}</span>
                        {{ e.note }}
                        <span v-if="e.life && e.residual != null"
                            >{{ e.life }} days ·
                            {{ money(e.residual, e.currency || current?.currency) }}</span
                        ><small class="block">Recorded {{ e.recorded }}</small>
                    </li>
                </ol></template
            >
        </article>
    </section>
</template>
<style scoped>
button[aria-pressed="true"] {
    box-shadow: 0 0 0 3px #93c5fd;
}
h2 {
    font-weight: 600;
}
</style>

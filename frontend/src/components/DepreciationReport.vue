<script setup lang="ts">
import { ref, watch, onBeforeUnmount } from "vue";
import { requestJson } from "../services/api";
import { today, money, type Options } from "../services/inventory";
defineProps<{ options: Options; canExport: boolean }>();
defineEmits<{ open: [id: number] }>();
const dimensions = ["company", "site", "category", "user", "id"] as const;
type Dimension = (typeof dimensions)[number];
const columns = [
    "cost",
    "opening",
    "period",
    "accumulated",
    "adjustments",
    "closing",
    "residual",
] as const;
const titles = [
    "Acquisition cost",
    "Opening value",
    "Period depreciation",
    "Accumulated depreciation",
    "Damage reductions",
    "Closing value",
    "Residual value",
];
type Figures = Record<(typeof columns)[number], number | null>;
type Row = Record<Dimension, number> & {
    groupName: string;
    tag: string;
    name: string;
    currency: string;
    original: Figures;
    updated: Figures;
    difference: number;
    pending: number | boolean;
    originalPending: number | boolean;
    count: number;
    history: boolean;
    late: string[];
    start: string;
    end: string;
};
type Result = { snapshot: string; total: number; items: Row[] };
const end = ref(today()),
    start = ref(end.value.slice(0, 7) + "-01"),
    period = ref("Month");
const group = ref<Dimension>("company"),
    filters = ref<Partial<Record<Dimension, string>>>({});
const query = ref(""),
    snapshot = ref(""),
    total = ref(0),
    page = ref(0),
    rows = ref<Row[]>([]);
const detail = ref<{ id: number; currency: string; name: string }>(),
    error = ref(""),
    loading = ref(false);
let controller: AbortController | undefined;
let generation = 0;
function range() {
    const date = new Date(end.value + "T00:00:00Z");
    if (!Number.isFinite(date.getTime()) || period.value === "Custom") return;
    if (period.value === "As of") {
        start.value = end.value;
        return;
    }
    const months = period.value === "Month" ? 1 : period.value === "Quarter" ? 3 : 12;
    const month = Math.floor(date.getUTCMonth() / months) * months;
    const iso = (m: number, d: number) =>
        new Date(Date.UTC(date.getUTCFullYear(), m, d)).toISOString().slice(0, 10);
    start.value = iso(month, 1);
    end.value = [today(), iso(month + months, 0)].sort()[0];
}
function parameters(includePage = true) {
    const p = new URLSearchParams({ start: start.value, end: end.value, group: group.value });
    for (const key of dimensions) if (filters.value[key]) p.set(key, filters.value[key]!);
    if (query.value.trim()) p.set("q", query.value.trim());
    if (snapshot.value) p.set("snapshot", snapshot.value);
    if (detail.value) {
        p.set("detail", String(detail.value.id));
        p.set("currency", detail.value.currency);
    }
    if (includePage) p.set("page", String(page.value));
    return p;
}
async function load(reset = false) {
    controller?.abort();
    const current = ++generation;
    controller = new AbortController();
    if (reset) {
        snapshot.value = "";
        detail.value = undefined;
        page.value = 0;
    }
    rows.value = [];
    total.value = 0;
    error.value = "";
    loading.value = true;
    try {
        const result = await requestJson<Result>("/api/reports/depreciation?" + parameters(), {
            signal: controller.signal,
        });
        if (current !== generation) return;
        snapshot.value = result.snapshot;
        rows.value = result.items;
        total.value = result.total;
    } catch (e) {
        if (current === generation && !controller.signal.aborted)
            error.value = e instanceof Error ? e.message : "Report failed";
    } finally {
        if (current === generation) loading.value = false;
    }
}
function invalidate() {
    controller?.abort();
    generation++;
    rows.value = [];
    total.value = 0;
    snapshot.value = "";
    detail.value = undefined;
    page.value = 0;
    loading.value = false;
}
watch([start, end, period, group, filters, query], invalidate, { deep: true });
onBeforeUnmount(invalidate);
function select(row: Row) {
    detail.value = { id: row[group.value], currency: row.currency || "", name: row.groupName };
    page.value = 0;
    void load();
}
function back() {
    detail.value = undefined;
    page.value = 0;
    void load();
}
function next(delta: number) {
    page.value += delta;
    void load();
}
function download(format: string) {
    const p = parameters(false);
    p.set("export", format);
    window.location.assign("/api/reports/depreciation?" + p);
}
</script>
<template>
    <section>
        <form @submit.prevent="load(true)">
            <h2>Depreciation report</h2>
            <label
                >Period<select v-model="period" @change="range">
                    <option v-for="p in ['Month', 'Quarter', 'Year', 'Custom', 'As of']" :key="p">
                        {{ p }}
                    </option>
                </select></label
            >
            <label
                >From<input required type="date" v-model="start" :disabled="period !== 'Custom'"
            /></label>
            <label
                >Through<input required type="date" v-model="end" :max="today()" @change="range"
            /></label>
            <label
                >Group by<select v-model="group">
                    <option v-for="k in dimensions" :key="k">{{ k }}</option>
                </select></label
            >
            <label v-for="k in dimensions" :key="k"
                >Filter by {{ k }} ID<input v-model="filters[k]" type="number" min="1"
            /></label>
            <label>Asset tag or name<input v-model="query" type="search" maxlength="100" /></label>
            <button :disabled="loading">Run report</button>
        </form>
        <p role="alert" v-if="error">{{ error }}</p>
        <p role="status" v-if="loading">Loading report</p>
        <template v-if="snapshot">
            <div class="flex flex-wrap gap-2 my-4" v-if="canExport">
                <button v-for="f in ['csv', 'xlsx', 'pdf']" :key="f" @click="download(f)">
                    Export {{ f.toUpperCase() }}
                </button>
            </div>
            <h3 v-if="detail">{{ detail.name }} · {{ detail.currency }}</h3>
            <button v-if="detail" @click="back">Back to summary</button>
            <p>{{ total }} {{ detail ? "assets" : "groups" }}</p>
            <div class="overflow-auto">
                <table>
                    <thead>
                        <tr>
                            <th>{{ detail ? "Asset" : "Group" }}</th>
                            <th>Version</th>
                            <th v-for="title in titles" :key="title">{{ title }}</th>
                            <th>Change</th>
                            <th>Pending</th>
                        </tr>
                    </thead>
                    <tbody>
                        <template v-for="(row, index) in rows" :key="index"
                            ><tr v-for="version in ['original', 'updated'] as const" :key="version">
                                <td>
                                    <button v-if="!detail" @click="select(row)">
                                        {{ row.groupName }} ·
                                        {{ row.currency || "Currency pending" }}
                                    </button>
                                    <button
                                        v-else
                                        :disabled="!row.history"
                                        @click="$emit('open', row.id)"
                                    >
                                        #{{ row.id }} {{ row.tag }} · {{ row.name }}
                                    </button>
                                </td>
                                <td>{{ version }}</td>
                                <td v-for="key in columns" :key="key">
                                    {{ money(row[version][key], row.currency) }}
                                </td>
                                <td>
                                    {{
                                        version === "updated"
                                            ? money(row.difference, row.currency)
                                            : ""
                                    }}
                                </td>
                                <td>
                                    {{ version === "updated" ? row.pending : row.originalPending }}
                                </td>
                            </tr>
                            <tr v-if="detail && row.late?.length">
                                <td colspan="11">Late entries · {{ row.late.join(", ") }}</td>
                            </tr></template
                        >
                    </tbody>
                </table>
            </div>
            <button :disabled="page === 0 || loading" @click="next(-1)">Previous</button
            ><span> Page {{ page + 1 }} </span
            ><button :disabled="(page + 1) * 20 >= total || loading" @click="next(1)">Next</button>
        </template>
    </section>
</template>
<style scoped>
td,
th {
    padding: 0.7rem;
    text-align: left;
    border-bottom: 1px solid #94a3b8;
}
td {
    white-space: nowrap;
}
</style>

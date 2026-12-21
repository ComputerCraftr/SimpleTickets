<script setup lang="ts" generic="T extends { id: number }">
import { pageSizes } from "../../pagination";
import { computed } from "vue";
import BaseCard from "./BaseCard.vue";
import PrimaryButton from "./PrimaryButton.vue";

const props = withDefaults(
    defineProps<{
        items: T[];
        totalCount: number;
        itemsPerPage: number;
        currentPage: number;
        listId?: string;
        listTitleId?: string;
        showBackToSearch?: boolean;
        showPerPageSelect?: boolean;
    }>(),
    {
        listId: "paginatedList",
        listTitleId: "paginatedListTitle",
        showBackToSearch: false,
        showPerPageSelect: true,
    },
);

const emit = defineEmits<{
    (e: "page-change", page: number): void;
    (e: "per-page-change", perPage: number): void;
    (e: "back-to-search"): void;
}>();

const totalPages = computed(() => Math.max(1, Math.ceil(props.totalCount / props.itemsPerPage)));

const handlePerPageChange = (event: Event) => {
    const target = event.target as HTMLSelectElement;
    emit("per-page-change", Number(target.value));
};
</script>

<template>
    <BaseCard as="section" :aria-labelledby="listTitleId" class="w-full max-w-5xl mx-auto">
        <div class="flex flex-wrap items-center justify-between gap-3">
            <div>
                <h2 :id="listTitleId" class="text-lg font-bold text-slate-900 dark:text-slate-50">
                    <slot name="title">Results</slot>
                </h2>
                <p class="text-sm text-slate-700 dark:text-slate-200">
                    <slot name="count">{{ totalCount.toLocaleString() }} items</slot>
                </p>
            </div>

            <div class="flex flex-wrap items-center gap-3">
                <label
                    v-if="showPerPageSelect"
                    :for="`${listId}-per-page`"
                    class="inline-flex items-center gap-2 text-sm text-slate-800 dark:text-slate-100"
                >
                    <span>Per page</span>
                    <select
                        :id="`${listId}-per-page`"
                        :value="itemsPerPage"
                        @change="handlePerPageChange"
                        class="rounded-md border border-slate-300 bg-white px-2 py-1 text-sm text-slate-900 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                    >
                        <option v-for="size in pageSizes" :key="size" :value="size">
                            {{ size }}
                        </option>
                    </select>
                </label>

                <PrimaryButton
                    v-if="showBackToSearch"
                    size="sm"
                    variant="secondary"
                    @click="emit('back-to-search')"
                >
                    Back to Search
                </PrimaryButton>
            </div>
        </div>

        <p
            v-if="items.length === 0"
            class="py-6 text-center text-sm text-slate-700 dark:text-slate-200"
        >
            No matching records found.
        </p>

        <ul
            v-else
            :id="listId"
            class="divide-y divide-slate-200 dark:divide-slate-700 border border-slate-200 dark:border-slate-700 rounded-md overflow-hidden"
        >
            <li v-for="item in items" :key="item.id">
                <slot name="item" :item="item" />
            </li>
        </ul>

        <nav
            v-if="totalPages > 1"
            aria-label="Pagination"
            class="flex flex-wrap items-center justify-between gap-3 pt-2"
        >
            <p class="text-sm text-slate-700 dark:text-slate-200">
                Page {{ currentPage }} of {{ totalPages }}
            </p>
            <div class="flex items-center gap-2">
                <PrimaryButton
                    size="sm"
                    variant="secondary"
                    :disabled="currentPage <= 1"
                    @click="emit('page-change', currentPage - 1)"
                >
                    Previous
                </PrimaryButton>
                <PrimaryButton
                    size="sm"
                    variant="secondary"
                    :disabled="currentPage >= totalPages"
                    @click="emit('page-change', currentPage + 1)"
                >
                    Next
                </PrimaryButton>
            </div>
        </nav>
    </BaseCard>
</template>

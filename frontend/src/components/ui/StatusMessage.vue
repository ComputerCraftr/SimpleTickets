<script setup lang="ts">
defineProps<{
    errors: string[];
    successes: string[];
}>();

const emit = defineEmits<{
    (e: "clear"): void;
}>();
</script>

<template>
    <div v-if="errors.length > 0 || successes.length > 0" class="space-y-2">
        <div
            v-if="errors.length > 0"
            role="alert"
            class="rounded-md border border-red-300 bg-red-50 px-4 py-3 text-sm text-red-900 dark:border-red-700 dark:bg-red-950/60 dark:text-red-100 flex items-start justify-between gap-3"
        >
            <ul class="list-disc pl-5 space-y-1">
                <li v-for="(err, idx) in errors" :key="`err-${idx}`">{{ err }}</li>
            </ul>
            <button
                type="button"
                @click="emit('clear')"
                class="text-sm font-semibold underline shrink-0 cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-red-600 rounded"
                aria-label="Dismiss error messages"
            >
                Dismiss
            </button>
        </div>

        <div
            v-if="successes.length > 0"
            role="status"
            aria-live="polite"
            class="rounded-md border border-emerald-300 bg-emerald-50 px-4 py-3 text-sm text-emerald-900 dark:border-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-100 flex items-start justify-between gap-3"
        >
            <ul class="list-disc pl-5 space-y-1">
                <li v-for="(msg, idx) in successes" :key="`ok-${idx}`">{{ msg }}</li>
            </ul>
            <button
                type="button"
                @click="emit('clear')"
                class="text-sm font-semibold underline shrink-0 cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-emerald-600 rounded"
                aria-label="Dismiss status messages"
            >
                Dismiss
            </button>
        </div>
    </div>
</template>

<script setup lang="ts">
withDefaults(
    defineProps<{
        message?: string;
    }>(),
    {
        message: "Loading...",
    },
);
</script>

<template>
    <div
        role="status"
        aria-live="polite"
        class="flex items-center justify-center gap-3 py-8 text-sm font-medium text-slate-800 dark:text-slate-100"
    >
        <span
            aria-hidden="true"
            class="h-5 w-5 animate-spin rounded-full border-2 border-brand-700 border-t-transparent dark:border-brand-200 dark:border-t-transparent"
        ></span>
        <span>{{ message }}</span>
    </div>
</template>

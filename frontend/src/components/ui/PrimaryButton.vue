<script setup lang="ts">
withDefaults(
    defineProps<{
        type?: "button" | "submit" | "reset";
        variant?: "primary" | "secondary" | "danger" | "inverse";
        size?: "sm" | "md";
        disabled?: boolean;
    }>(),
    {
        type: "button",
        variant: "primary",
        size: "md",
        disabled: false,
    },
);
</script>

<template>
    <button
        :type="type"
        :disabled="disabled"
        :class="[
            'inline-flex items-center justify-center gap-2 rounded-md font-semibold transition cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 focus-visible:ring-offset-1 dark:focus-visible:ring-offset-slate-800 disabled:opacity-50 disabled:cursor-not-allowed',
            size === 'sm' ? 'px-3 py-1.5 text-sm' : 'px-4 py-2 text-sm',
            variant === 'primary'
                ? 'bg-brand-700 text-white hover:bg-brand-800 dark:bg-brand-600 dark:hover:bg-brand-500'
                : variant === 'secondary'
                  ? 'bg-slate-200 text-slate-900 hover:bg-slate-300 dark:bg-slate-700 dark:text-slate-100 dark:hover:bg-slate-600'
                  : variant === 'danger'
                    ? 'bg-red-700 text-white hover:bg-red-800 dark:bg-red-600 dark:hover:bg-red-500'
                    : 'bg-white text-brand-900 hover:bg-slate-100 dark:bg-slate-900 dark:text-slate-100 dark:hover:bg-slate-800',
        ]"
    >
        <slot />
    </button>
</template>

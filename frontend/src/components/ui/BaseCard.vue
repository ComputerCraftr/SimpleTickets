<script setup lang="ts">
/**
 * Standard reusable Card container that centralizes primary surface styling
 * (background, borders, rounded corners, dark mode) with semantic tag polymorphism.
 */
withDefaults(
    defineProps<{
        as?: string;
        paddingClass?: string;
        gapClass?: string;
    }>(),
    {
        as: "div",
        paddingClass: "p-4 sm:p-6",
        gapClass: "space-y-6",
    },
);
</script>

<template>
    <component
        :is="as"
        :class="[
            'bg-white border border-slate-200 rounded-lg dark:bg-slate-800 dark:border-slate-700 flex flex-col shadow-sm dark:shadow-none',
            paddingClass,
            gapClass,
        ]"
    >
        <slot />
    </component>
</template>

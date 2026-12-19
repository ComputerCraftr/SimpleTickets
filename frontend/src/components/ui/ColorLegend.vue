<script setup lang="ts">
export interface ColorLegendItem {
    label: string;
    swatchClass: string;
    shape?: "dot" | "square";
}

withDefaults(
    defineProps<{
        items: ColorLegendItem[];
        ariaLabel?: string;
    }>(),
    {
        ariaLabel: "Color legend",
    },
);
</script>

<template>
    <ul
        :aria-label="ariaLabel"
        class="flex flex-wrap items-center gap-x-4 gap-y-2 text-sm text-slate-800 dark:text-slate-100"
    >
        <li v-for="item in items" :key="item.label" class="inline-flex items-center gap-2">
            <span
                aria-hidden="true"
                :class="[
                    'inline-block shrink-0',
                    item.shape === 'square' ? 'h-3 w-3 rounded-xs' : 'h-2.5 w-2.5 rounded-full',
                    item.swatchClass,
                ]"
            ></span>
            <span>{{ item.label }}</span>
        </li>
    </ul>
</template>

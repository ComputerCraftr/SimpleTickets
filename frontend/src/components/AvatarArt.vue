<script setup lang="ts">
defineProps<{ preset: "sun" | "moon" | "leaf" | "wave" }>();
</script>
<template>
    <svg viewBox="0 0 64 64" aria-hidden="true" class="inline-block h-full w-full rounded-full">
        <circle cx="32" cy="32" r="32" fill="#164e63" />
        <g
            fill="none"
            stroke="#fff7d6"
            stroke-width="4"
            stroke-linecap="round"
            stroke-linejoin="round"
        >
            <g v-if="preset === 'sun'">
                <circle cx="32" cy="32" r="10" />
                <path d="M32 9v6m0 34v6M9 32h6m34 0h6M16 16l4 4m24 24 4 4M48 16l-4 4M20 44l-4 4" />
            </g>
            <path v-else-if="preset === 'moon'" d="M41 14a20 20 0 1 0 9 30A19 19 0 0 1 41 14Z" />
            <path
                v-else-if="preset === 'leaf'"
                d="M14 48c3-24 18-34 36-32-1 20-12 32-36 32Zm1-1 23-20"
            />
            <path v-else d="M8 26c8-10 16 10 24 0s16 10 24 0M8 39c8-10 16 10 24 0s16 10 24 0" />
        </g>
    </svg>
</template>

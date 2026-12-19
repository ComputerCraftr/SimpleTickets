<script setup lang="ts">
defineProps<{
    id?: string;
    title: string;
    description?: string;
}>();
</script>

<template>
    <header class="space-y-1">
        <h1 :id="id" class="text-xl sm:text-2xl font-bold text-slate-900 dark:text-slate-50">
            {{ title }}
        </h1>
        <p v-if="description" class="text-sm text-slate-700 dark:text-slate-200">
            {{ description }}
        </p>
    </header>
</template>

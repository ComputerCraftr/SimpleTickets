<script setup lang="ts">
defineProps<{
    forId: string;
    value: string;
    required?: boolean;
}>();
</script>

<template>
    <label :for="forId" class="block text-sm font-semibold text-slate-800 dark:text-slate-100 mb-1">
        {{ value }}
        <span v-if="required" class="text-red-700 dark:text-red-300" aria-hidden="true">*</span>
    </label>
</template>

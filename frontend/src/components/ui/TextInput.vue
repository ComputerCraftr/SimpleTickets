<script setup lang="ts">
const model = defineModel<string>({ default: "" });

withDefaults(
    defineProps<{
        id: string;
        type?: string;
        placeholder?: string;
        ariaDescribedby?: string;
        required?: boolean;
        min?: string | number;
        max?: string | number;
        step?: string | number;
        minlength?: string | number;
        maxlength?: string | number;
        inputmode?: "text" | "numeric" | "email" | "search" | "tel" | "url";
        autocomplete?: string;
    }>(),
    {
        type: "text",
        required: false,
        autocomplete: "off",
    },
);
</script>

<template>
    <input
        :id="id"
        v-model="model"
        :type="type"
        :placeholder="placeholder"
        :aria-describedby="ariaDescribedby"
        :required="required"
        :min="min"
        :max="max"
        :step="step"
        :minlength="minlength"
        :maxlength="maxlength"
        :inputmode="inputmode"
        :autocomplete="autocomplete"
        class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 placeholder:text-slate-500 shadow-xs transition focus:border-brand-600 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 focus-visible:ring-offset-1 dark:border-slate-600 dark:bg-slate-900 dark:text-slate-100 dark:placeholder:text-slate-400 dark:focus-visible:ring-offset-slate-800"
    />
</template>

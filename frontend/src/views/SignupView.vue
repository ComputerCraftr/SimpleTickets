<script setup lang="ts">
import { minimumPasswordLength } from "../access";
import { onMounted, ref } from "vue";
import { useRouter } from "vue-router";
import { fetchSites, requestJson, sessionSchema, type SiteLocation } from "../services/api";

const firstName = ref("");
const lastName = ref("");
const email = ref("");
const password = ref("");
const companyName = ref("");
const siteLocationId = ref("");
const sites = ref<SiteLocation[]>([]);
onMounted(async () => {
    try {
        sites.value = await fetchSites();
    } catch {
        error.value = "Unable to load sites.";
    }
});
const error = ref("");
const busy = ref(false);
const router = useRouter();
async function submit() {
    busy.value = true;
    error.value = "";
    try {
        await requestJson(
            "/api/auth/signup",
            {
                method: "POST",
                body: JSON.stringify({
                    firstName: firstName.value,
                    lastName: lastName.value,
                    email: email.value,
                    password: password.value,
                    companyName: siteLocationId.value ? undefined : companyName.value || undefined,
                    siteLocationId: siteLocationId.value ? Number(siteLocationId.value) : undefined,
                }),
            },
            sessionSchema,
        );
        await router.push("/tickets");
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to create your account.";
    } finally {
        busy.value = false;
    }
}
</script>

<template>
    <div class="auth-card mx-auto max-w-md p-6">
        <h1 class="text-2xl font-bold">Create an account</h1>
        <p v-if="error" role="alert">{{ error }}</p>
        <form class="mt-4 grid gap-4" @submit.prevent="submit">
            <label
                >First name <input v-model="firstName" autocomplete="given-name" required
            /></label>
            <label
                >Last name <input v-model="lastName" autocomplete="family-name" required
            /></label>
            <label
                >Email <input v-model="email" autocomplete="email" type="email" required
            /></label>
            <label
                >Password
                <input
                    v-model="password"
                    autocomplete="new-password"
                    type="password"
                    :minlength="minimumPasswordLength"
                    required
            /></label>
            <label v-if="!siteLocationId"
                >Company <input v-model="companyName" autocomplete="organization"
            /></label>
            <label
                >Site (sets your company automatically)
                <select v-model="siteLocationId">
                    <option value="">Select a site</option>
                    <option v-for="site in sites" :key="site.id" :value="String(site.id)">
                        {{ site.companyName }} — {{ site.name }}
                    </option>
                </select>
            </label>
            <button type="submit" :disabled="busy">Create account</button>
        </form>
        <a class="underline" href="/login">Sign in to an existing account</a>
    </div>
</template>

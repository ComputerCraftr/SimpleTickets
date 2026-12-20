<script setup lang="ts">
import { ref } from "vue";
import { useRouter } from "vue-router";
import { login } from "../services/api";
import { useAuth } from "../composables/useAuth";

const email = ref("");
const password = ref("");
const error = ref("");
const busy = ref(false);
const router = useRouter();
const { refresh } = useAuth();

async function submit() {
    busy.value = true;
    error.value = "";
    try {
        await login(email.value, password.value);
        await refresh();
        await router.push("/tickets");
    } catch (e) {
        error.value = e instanceof Error ? e.message : "Unable to sign in.";
    } finally {
        busy.value = false;
    }
}
</script>

<template>
    <div class="auth-card mx-auto max-w-md p-6">
        <h1 class="text-2xl font-bold">Sign in</h1>
        <p v-if="error" role="alert">{{ error }}</p>
        <form class="mt-4 grid gap-4" @submit.prevent="submit">
            <label
                >Email <input v-model="email" autocomplete="username" type="email" required
            /></label>
            <label
                >Password
                <input v-model="password" autocomplete="current-password" type="password" required
            /></label>
            <button type="submit" :disabled="busy">Sign in</button>
        </form>
        <RouterLink class="underline" to="/signup">Create an account</RouterLink>
    </div>
</template>

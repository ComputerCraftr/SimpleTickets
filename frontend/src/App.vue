<script setup lang="ts">
import { onMounted, ref } from "vue";
import { RouterLink, RouterView, useRouter } from "vue-router";
import { requestJson, logout } from "./services/api";
import { useAuth } from "./composables/useAuth";

const { session, refresh } = useAuth();
const router = useRouter();
const sessionError = ref("");
async function sessionAction(action: () => Promise<unknown>, destination: string) {
    sessionError.value = "";
    try {
        await action();
        await refresh();
        await router.push(destination);
    } catch {
        sessionError.value = "Unable to update your session. Reload and try again.";
    }
}
async function signOut() {
    await sessionAction(logout, "/login");
}
async function stopImpersonating() {
    await sessionAction(
        () => requestJson("/api/auth/impersonate/stop", { method: "POST" }),
        "/tickets",
    );
}

const isDark = ref(false);

/**
 * Ensure Dark Reader yields to the app's native WCAG-verified Light and Dark
 * themes so double-inversion never degrades text contrast ratios.
 */
const ensureDarkReaderLock = () => {
    if (typeof document === "undefined") return;
    if (!document.querySelector('meta[name="darkreader-lock"]')) {
        const meta = document.createElement("meta");
        meta.name = "darkreader-lock";
        document.head.appendChild(meta);
    }
};

const applyTheme = (dark: boolean) => {
    isDark.value = dark;
    const root = document.documentElement;
    root.classList.toggle("dark", dark);
    root.setAttribute("data-theme", dark ? "dark" : "light");
    root.style.colorScheme = dark ? "dark" : "light";
    ensureDarkReaderLock();

    try {
        localStorage.setItem("simple-tickets-theme", dark ? "dark" : "light");
    } catch {
        // Ignore storage errors in private browsing or restricted environments
    }
};

const toggleTheme = () => {
    applyTheme(!isDark.value);
};

onMounted(() => {
    ensureDarkReaderLock();

    let saved: string | null;
    try {
        saved = localStorage.getItem("simple-tickets-theme");
    } catch {
        saved = null;
    }

    if (saved === "dark" || saved === "light") {
        applyTheme(saved === "dark");
    } else if (document.documentElement.classList.contains("dark")) {
        applyTheme(true);
    } else if (
        typeof window !== "undefined" &&
        typeof window.matchMedia === "function" &&
        window.matchMedia("(prefers-color-scheme: dark)").matches
    ) {
        applyTheme(true);
    } else {
        applyTheme(false);
    }
});
</script>

<template>
    <div
        class="min-h-screen flex flex-col bg-slate-50 text-slate-900 dark:bg-slate-950 dark:text-slate-100"
    >
        <a
            href="#main-content"
            class="sr-only focus:not-sr-only focus:absolute focus:top-2 focus:left-2 focus:z-50 focus:rounded focus:bg-brand-700 focus:px-4 focus:py-2 focus:text-white focus:outline-none"
        >
            Skip to main content
        </a>

        <p v-if="sessionError" role="alert" class="p-3 text-center">{{ sessionError }}</p>
        <div v-if="session.impersonating" role="status" class="bg-amber-200 p-3 text-slate-950">
            You are impersonating {{ session.user?.name || session.user?.email }}.
            <button class="underline" type="button" @click="stopImpersonating">
                Stop impersonating
            </button>
        </div>
        <header
            class="bg-white dark:bg-slate-900 border-b border-slate-200 dark:border-slate-800 shadow-xs"
        >
            <div
                class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 min-h-16 flex flex-wrap items-center justify-between gap-3 py-3"
            >
                <div class="flex flex-wrap items-center gap-4">
                    <RouterLink
                        to="/"
                        class="text-lg font-bold tracking-tight text-brand-700 dark:text-brand-200 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 rounded"
                    >
                        SimpleTickets
                    </RouterLink>

                    <nav
                        aria-label="Primary navigation"
                        class="flex flex-wrap items-center gap-3 text-sm font-semibold"
                    >
                        <RouterLink
                            v-if="session.authenticated"
                            to="/tickets"
                            active-class="bg-brand-700 text-white dark:bg-brand-600"
                            class="px-3 py-1.5 rounded-md text-sm font-semibold text-slate-800 hover:bg-slate-100 dark:text-slate-100 dark:hover:bg-slate-800 transition focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            Tickets
                        </RouterLink>
                        <RouterLink
                            v-if="session.permissions?.includes('reports.view')"
                            to="/calendar"
                            active-class="bg-brand-700 text-white dark:bg-brand-600"
                            class="px-3 py-1.5 rounded-md text-sm font-semibold text-slate-800 hover:bg-slate-100 dark:text-slate-100 dark:hover:bg-slate-800 transition focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            Statistics Calendar
                        </RouterLink>
                        <RouterLink
                            v-if="
                                session.permissions?.some((permission) =>
                                    [
                                        'accounts.manage',
                                        'sites.manage',
                                        'accounts.impersonate',
                                    ].includes(permission),
                                )
                            "
                            to="/admin"
                            >Administration</RouterLink
                        >
                        <RouterLink v-if="!session.authenticated" to="/login">Sign in</RouterLink>
                        <button v-else type="button" @click="signOut">Sign out</button>
                    </nav>
                </div>

                <button
                    type="button"
                    data-theme-toggle="true"
                    :aria-pressed="isDark"
                    :aria-label="isDark ? 'Switch to light mode' : 'Switch to dark mode'"
                    @click="toggleTheme"
                    class="inline-flex items-center gap-2 px-3 py-1.5 rounded-md border border-slate-400 dark:border-slate-500 bg-slate-100 dark:bg-slate-800 text-sm font-semibold text-slate-900 dark:text-slate-50 hover:bg-slate-200 dark:hover:bg-slate-700 transition cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 focus-visible:ring-offset-1 dark:focus-visible:ring-offset-slate-900"
                >
                    <span
                        aria-hidden="true"
                        :class="[
                            'inline-block h-2.5 w-2.5 rounded-full border',
                            isDark
                                ? 'bg-amber-300 border-amber-200'
                                : 'bg-slate-800 border-slate-900',
                        ]"
                    ></span>
                    <span>{{ isDark ? "Light Mode" : "Dark Mode" }}</span>
                </button>
            </div>
        </header>

        <main id="main-content" class="flex-1 max-w-7xl w-full mx-auto px-4 sm:px-6 lg:px-8 py-8">
            <RouterView :key="session.user?.id" />
        </main>

        <footer
            class="border-t border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 py-4"
        >
            <div
                class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 text-xs text-slate-700 dark:text-slate-300 flex flex-wrap items-center justify-between gap-2"
            >
                <span>SimpleTickets &mdash; Yesod + PostgreSQL 19 + Vue 3 + Tailwind CSS v4</span>
                <span>WCAG Accessible Interface</span>
            </div>
        </footer>
    </div>
</template>

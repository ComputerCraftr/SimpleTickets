<script setup lang="ts">
import { onMounted, ref } from "vue";
import { RouterLink, RouterView } from "vue-router";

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

    let saved: string | null = null;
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

        <header
            class="bg-white dark:bg-slate-900 border-b border-slate-200 dark:border-slate-800 shadow-xs"
        >
            <div
                class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 h-16 flex items-center justify-between gap-4"
            >
                <div class="flex items-center gap-6">
                    <RouterLink
                        to="/"
                        class="text-lg font-bold tracking-tight text-brand-700 dark:text-brand-200 focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 rounded"
                    >
                        SimpleTickets
                    </RouterLink>

                    <nav aria-label="Primary navigation" class="flex items-center gap-2">
                        <RouterLink
                            to="/tickets"
                            active-class="bg-brand-700 text-white dark:bg-brand-600"
                            class="px-3 py-1.5 rounded-md text-sm font-semibold text-slate-800 hover:bg-slate-100 dark:text-slate-100 dark:hover:bg-slate-800 transition focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            Tickets
                        </RouterLink>
                        <RouterLink
                            to="/calendar"
                            active-class="bg-brand-700 text-white dark:bg-brand-600"
                            class="px-3 py-1.5 rounded-md text-sm font-semibold text-slate-800 hover:bg-slate-100 dark:text-slate-100 dark:hover:bg-slate-800 transition focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
                        >
                            Statistics Calendar
                        </RouterLink>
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
            <RouterView />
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

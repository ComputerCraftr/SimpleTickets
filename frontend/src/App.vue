<script setup lang="ts">
import { onMounted, ref } from "vue";
import { RouterLink, RouterView } from "vue-router";

const isDark = ref(false);

const applyTheme = (dark: boolean) => {
  isDark.value = dark;
  document.documentElement.classList.toggle("dark", dark);
  try {
    localStorage.setItem("simple-tickets-theme", dark ? "dark" : "light");
  } catch {
    // Ignore storage errors in private browsing or test environments
  }
};

const toggleTheme = () => {
  applyTheme(!isDark.value);
};

onMounted(() => {
  let saved: string | null = null;
  try {
    saved = localStorage.getItem("simple-tickets-theme");
  } catch {
    saved = null;
  }
  if (saved === "dark" || saved === "light") {
    applyTheme(saved === "dark");
  } else {
    isDark.value = document.documentElement.classList.contains("dark");
  }
});
</script>

<template>
  <div class="min-h-screen flex flex-col bg-slate-50 text-slate-900 dark:bg-slate-950 dark:text-slate-100">
    <a
      href="#main-content"
      class="sr-only focus:not-sr-only focus:absolute focus:top-2 focus:left-2 focus:z-50 focus:rounded focus:bg-brand-700 focus:px-4 focus:py-2 focus:text-white focus:outline-none"
    >
      Skip to main content
    </a>

    <header class="bg-white dark:bg-slate-900 border-b border-slate-200 dark:border-slate-800 shadow-xs">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 h-16 flex items-center justify-between gap-4">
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
          :aria-pressed="isDark"
          @click="toggleTheme"
          class="px-3 py-1.5 rounded-md border border-slate-300 dark:border-slate-600 bg-slate-100 dark:bg-slate-800 text-sm font-semibold text-slate-900 dark:text-slate-100 hover:bg-slate-200 dark:hover:bg-slate-700 transition cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600"
        >
          {{ isDark ? "Light Mode" : "Dark Mode" }}
        </button>
      </div>
    </header>

    <main id="main-content" class="flex-1 max-w-7xl w-full mx-auto px-4 sm:px-6 lg:px-8 py-8">
      <RouterView />
    </main>

    <footer class="border-t border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 py-4">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 text-xs text-slate-700 dark:text-slate-300 flex flex-wrap items-center justify-between gap-2">
        <span>SimpleTickets &mdash; Yesod + PostgreSQL 19 + Vue 3 + Tailwind CSS v4</span>
        <span>WCAG Accessible Interface</span>
      </div>
    </footer>
  </div>
</template>

<script setup lang="ts">
import { computed } from "vue";
import ColorLegend, { type ColorLegendItem } from "./ui/ColorLegend.vue";
import type { CalendarDayStat } from "../types/tickets";

interface CalendarDayCell {
    day: number;
    date: string;
    ariaLabel: string;
    stat: CalendarDayStat | null;
    statusLevel: "none" | "resolved" | "open" | "urgent";
    isOutOfBounds: boolean;
}

interface CalendarMonthBlock {
    key: string;
    label: string;
    year: number;
    monthIndex: number;
    leadingBlanks: number;
    days: CalendarDayCell[];
}

const MONTH_NAMES = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
] as const;

const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] as const;

const props = withDefaults(
    defineProps<{
        startDate: string;
        endDate: string;
        selectedDate: string | null;
        dailyStats?: CalendarDayStat[];
        legendItems?: ColorLegendItem[];
        showLegend?: boolean;
        disabled?: boolean;
    }>(),
    {
        dailyStats: () => [],
        legendItems: () => [
            {
                label: "High-Priority / Urgent Open",
                swatchClass: "bg-red-600 dark:bg-red-400 border border-red-800 dark:border-red-300",
                shape: "dot",
            },
            {
                label: "Open Tickets",
                swatchClass:
                    "bg-amber-500 dark:bg-amber-400 border border-amber-700 dark:border-amber-300",
                shape: "dot",
            },
            {
                label: "All Tickets Resolved",
                swatchClass:
                    "bg-emerald-600 dark:bg-emerald-400 border border-emerald-800 dark:border-emerald-300",
                shape: "dot",
            },
        ],
        showLegend: true,
        disabled: false,
    },
);

const emit = defineEmits<{
    (e: "select-date", date: string): void;
}>();

const pad2 = (value: number): string => String(value).padStart(2, "0");

const parseYearMonth = (isoDate: string): { year: number; monthIndex: number } | null => {
    const parts = isoDate.split("-").map(Number);
    if (parts.length !== 3 || parts.some(Number.isNaN)) return null;
    const [year, month] = parts as [number, number, number];
    if (month < 1 || month > 12) return null;
    return { year, monthIndex: month - 1 };
};

const statsByDate = computed(() => {
    const map = new Map<string, CalendarDayStat>();
    for (const item of props.dailyStats) {
        map.set(item.date, item);
    }
    return map;
});

const todayIso = computed(() => {
    const now = new Date();
    return `${now.getFullYear()}-${pad2(now.getMonth() + 1)}-${pad2(now.getDate())}`;
});

const months = computed<CalendarMonthBlock[]>(() => {
    const startParts = parseYearMonth(props.startDate);
    const endParts = parseYearMonth(props.endDate);
    if (!startParts || !endParts || props.startDate > props.endDate) {
        return [];
    }

    const result: CalendarMonthBlock[] = [];
    const lookup = statsByDate.value;

    let year = startParts.year;
    let monthIndex = startParts.monthIndex;
    let safetyCounter = 0;

    while (
        (year < endParts.year || (year === endParts.year && monthIndex <= endParts.monthIndex)) &&
        safetyCounter < 24
    ) {
        const firstDayOfWeek = new Date(year, monthIndex, 1).getDay();
        const daysInMonth = new Date(year, monthIndex + 1, 0).getDate();
        const monthName = MONTH_NAMES[monthIndex]!;

        const days: CalendarDayCell[] = [];
        for (let day = 1; day <= daysInMonth; day++) {
            const isoDate = `${year}-${pad2(monthIndex + 1)}-${pad2(day)}`;
            const isOutOfBounds = isoDate < props.startDate || isoDate > props.endDate;
            const stat = !isOutOfBounds ? (lookup.get(isoDate) ?? null) : null;

            let statusLevel: CalendarDayCell["statusLevel"] = "none";
            if (stat && stat.totalCreated > 0) {
                if (stat.highPriorityCount > 0 && stat.openCount > 0) {
                    statusLevel = "urgent";
                } else if (stat.openCount > 0) {
                    statusLevel = "open";
                } else {
                    statusLevel = "resolved";
                }
            }

            let ariaLabel = `${monthName} ${day}, ${year}`;
            if (isOutOfBounds) {
                ariaLabel += ", outside selected date range";
            } else if (stat && stat.totalCreated > 0) {
                ariaLabel += `, ${stat.totalCreated} ${stat.totalCreated === 1 ? "ticket" : "tickets"} (${stat.openCount} open, ${stat.resolvedCount} resolved)`;
            } else {
                ariaLabel += ", no tickets";
            }

            days.push({
                day,
                date: isoDate,
                ariaLabel,
                stat,
                statusLevel,
                isOutOfBounds,
            });
        }

        result.push({
            key: `${year}-${pad2(monthIndex + 1)}`,
            label: `${monthName} ${year}`,
            year,
            monthIndex,
            leadingBlanks: firstDayOfWeek,
            days,
        });

        monthIndex++;
        if (monthIndex > 11) {
            monthIndex = 0;
            year++;
        }
        safetyCounter++;
    }

    return result;
});

const handleDayClick = (dayItem: CalendarDayCell) => {
    if (props.disabled || dayItem.isOutOfBounds) return;
    emit("select-date", dayItem.date);
};
</script>

<template>
    <div
        role="region"
        :aria-label="`Ticket statistics calendar (${startDate} to ${endDate})`"
        class="space-y-4"
    >
        <ColorLegend
            v-if="showLegend"
            :items="legendItems"
            aria-label="Calendar ticket status legend"
        />

        <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
            <section
                v-for="month in months"
                :key="month.key"
                :aria-labelledby="`month-${month.key}`"
                class="bg-white dark:bg-slate-800 border border-slate-300 dark:border-slate-700 rounded-lg shadow-sm dark:shadow-none overflow-hidden flex flex-col"
            >
                <h2
                    :id="`month-${month.key}`"
                    class="bg-brand-700 dark:bg-brand-800 text-white text-center font-semibold text-sm sm:text-base py-2 px-3"
                >
                    {{ month.label }}
                </h2>

                <div class="p-3 flex-1">
                    <div
                        class="grid grid-cols-7 gap-1 text-center text-xs sm:text-sm font-semibold text-slate-800 dark:text-slate-100 mb-1"
                        aria-hidden="true"
                    >
                        <span v-for="weekday in WEEKDAYS" :key="weekday" class="py-1">
                            {{ weekday }}
                        </span>
                    </div>

                    <div class="grid grid-cols-7 gap-1 text-center">
                        <span
                            v-for="blank in month.leadingBlanks"
                            :key="`blank-${month.key}-${blank}`"
                            class="h-11"
                            aria-hidden="true"
                        ></span>

                        <button
                            v-for="dayItem in month.days"
                            :key="dayItem.date"
                            type="button"
                            :disabled="disabled || dayItem.isOutOfBounds"
                            :aria-label="dayItem.ariaLabel"
                            :aria-pressed="selectedDate === dayItem.date"
                            :data-date="dayItem.date"
                            :data-ticket-count="dayItem.stat?.totalCreated ?? 0"
                            @click="handleDayClick(dayItem)"
                            :class="[
                                'h-11 w-full rounded flex flex-col items-center justify-center text-sm font-medium leading-none transition cursor-pointer focus:outline-none focus-visible:ring-2 focus-visible:ring-brand-600 focus-visible:ring-offset-1 dark:focus-visible:ring-offset-slate-800 disabled:opacity-40 disabled:cursor-not-allowed',
                                selectedDate === dayItem.date
                                    ? 'bg-brand-700 text-white font-bold shadow-xs dark:bg-brand-600'
                                    : dayItem.date === todayIso && !dayItem.isOutOfBounds
                                      ? 'bg-brand-50 text-brand-900 ring-1 ring-brand-600 hover:bg-brand-100 dark:bg-brand-950 dark:text-brand-200 dark:ring-brand-400 dark:hover:bg-brand-900'
                                      : 'text-slate-800 hover:bg-slate-100 dark:text-slate-100 dark:hover:bg-slate-700',
                            ]"
                        >
                            <span>{{ dayItem.day }}</span>
                            <span
                                v-if="dayItem.stat && dayItem.stat.totalCreated > 0"
                                class="mt-1 inline-flex items-center gap-0.5 text-[11px] font-semibold leading-none"
                                aria-hidden="true"
                            >
                                <span
                                    :data-status-dot="dayItem.statusLevel"
                                    :class="[
                                        'h-1.5 w-1.5 rounded-full',
                                        dayItem.statusLevel === 'urgent'
                                            ? selectedDate === dayItem.date
                                                ? 'bg-red-200 ring-1 ring-white'
                                                : 'bg-red-600 dark:bg-red-400'
                                            : dayItem.statusLevel === 'open'
                                              ? selectedDate === dayItem.date
                                                  ? 'bg-amber-200 ring-1 ring-white'
                                                  : 'bg-amber-500 dark:bg-amber-400'
                                              : selectedDate === dayItem.date
                                                ? 'bg-emerald-200 ring-1 ring-white'
                                                : 'bg-emerald-600 dark:bg-emerald-400',
                                    ]"
                                ></span>
                                <span>{{ dayItem.stat.totalCreated }}</span>
                            </span>
                        </button>
                    </div>
                </div>
            </section>
        </div>
    </div>
</template>

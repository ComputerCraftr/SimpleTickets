<script setup lang="ts">
import { ref, watch } from "vue";
import { z } from "zod";
import { requestJson } from "../services/api";
import AvatarArt from "../components/AvatarArt.vue";
import { useAuth } from "../composables/useAuth";

const presets = [
    { id: "sun", name: "Sun" },
    { id: "moon", name: "Moon" },
    { id: "leaf", name: "Leaf" },
    { id: "wave", name: "Wave" },
] as const;
const avatarSchema = z.discriminatedUnion("uploaded", [
    z.object({
        preset: z.enum(["sun", "moon", "leaf", "wave"]).nullable(),
        uploaded: z.literal(false),
    }),
    z.object({ preset: z.null(), uploaded: z.literal(true) }),
]);
const avatar = ref<z.infer<typeof avatarSchema>>({ preset: null, uploaded: false });
const { session } = useAuth();
const error = ref("");
const message = ref("");
const busy = ref(false);
const imageError = ref(false);
const revision = ref(0);
let controller: AbortController | undefined;
async function change(init?: RequestInit) {
    controller?.abort();
    controller = new AbortController();
    const { signal } = controller;
    busy.value = true;
    error.value = "";
    message.value = "";
    try {
        const result = await requestJson("/api/avatar", { ...init, signal }, avatarSchema);
        if (signal.aborted) return;
        avatar.value = result;
        imageError.value = false;
        revision.value++;
        if (init) message.value = "Avatar updated.";
    } catch (e) {
        if (signal.aborted) return;
        error.value = e instanceof Error ? e.message : "Unable to update avatar.";
    } finally {
        if (!signal.aborted) busy.value = false;
    }
}
function upload(event: Event) {
    const input = event.target as HTMLInputElement;
    const file = input.files?.[0];
    input.value = "";
    if (!file) return;
    if (!["image/png", "image/jpeg"].includes(file.type) || file.size > 1024 * 1024) {
        error.value = "Choose a PNG or JPEG image up to 1 MiB.";
        return;
    }
    void change({ method: "POST", headers: { "Content-Type": file.type }, body: file });
}
watch(
    () =>
        session.value.authenticated && !session.value.impersonating
            ? (session.value.user?.id ?? session.value.user?.email)
            : undefined,
    (owner, _, cleanup) => {
        avatar.value = { preset: null, uploaded: false };
        message.value = "";
        error.value = "";
        cleanup(() => controller?.abort());
        if (owner !== undefined) void change();
    },
    { immediate: true },
);
</script>

<template>
    <section class="mx-auto max-w-xl p-4">
        <h1 class="text-2xl font-bold">Your profile</h1>
        <p v-if="session.impersonating" role="alert">
            Avatar settings are unavailable during impersonation.
        </p>
        <template v-else-if="session.authenticated">
            <p>Your avatar is private to your account.</p>
            <div
                class="my-4 flex h-24 w-24 items-center justify-center rounded-full bg-brand-700 text-4xl text-white"
                role="img"
                aria-label="Current avatar"
            >
                <img
                    v-if="avatar.uploaded && !imageError"
                    :src="`/api/avatar/image?v=${revision}`"
                    alt="Your avatar"
                    class="h-full w-full rounded-full object-cover"
                    @error="imageError = true"
                />
                <AvatarArt v-else-if="avatar.preset" :preset="avatar.preset" />
                <span v-else aria-hidden="true">{{
                    (session.user?.name || session.user?.email || "?").slice(0, 1).toUpperCase()
                }}</span>
            </div>
            <fieldset :disabled="busy" class="my-4">
                <legend>Choose a preset avatar</legend>
                <div class="flex flex-wrap gap-2">
                    <button
                        v-for="preset in presets"
                        :key="preset.id"
                        type="button"
                        :aria-pressed="avatar.preset === preset.id"
                        class="rounded border border-slate-500 px-4 py-2 focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-600"
                        @click="
                            change({ method: 'PATCH', body: JSON.stringify({ preset: preset.id }) })
                        "
                    >
                        <span class="inline-block h-8 w-8 align-middle"
                            ><AvatarArt :preset="preset.id"
                        /></span>
                        {{ preset.name }}
                    </button>
                </div>
            </fieldset>
            <label
                >Upload PNG or JPEG, up to 1 MiB
                <input type="file" accept="image/png,image/jpeg" :disabled="busy" @change="upload"
            /></label>
            <button
                type="button"
                class="ml-2 rounded border border-slate-500 px-3 py-1"
                :disabled="busy"
                @click="change({ method: 'DELETE' })"
            >
                Remove avatar
            </button>
            <p v-if="message" role="status">{{ message }}</p>
            <p v-if="error" role="alert">{{ error }}</p>
        </template>
    </section>
</template>

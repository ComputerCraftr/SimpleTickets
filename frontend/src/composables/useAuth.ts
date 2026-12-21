import { ref } from "vue";
import { sessionSchema } from "../services/api";

import type { z } from "zod";
export type AuthSession = z.infer<typeof sessionSchema>;
const session = ref<AuthSession>({ authenticated: false });

export function useAuth() {
    async function refresh() {
        try {
            const response = await fetch("/api/auth/me", {
                credentials: "same-origin",
                cache: "no-store",
            });
            if (!response.ok) throw new Error("Unable to load your session.");
            const body: unknown = await response.json();
            session.value = sessionSchema.parse(body);
            return session.value;
        } catch (error) {
            session.value = { authenticated: false };
            throw error;
        }
    }
    return { session, refresh };
}

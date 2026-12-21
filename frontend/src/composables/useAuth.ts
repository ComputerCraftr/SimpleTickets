import { ref } from "vue";

export interface AuthSession {
    authenticated: boolean;
    impersonating?: boolean;
    permissions?: string[];
    roles?: { id: number; code: string; name: string }[];
    user?: { id?: number; name?: string; email?: string; roleCode?: string };
}
const session = ref<AuthSession>({ authenticated: false });

export function useAuth() {
    async function refresh() {
        try {
            const response = await fetch("/api/auth/me", {
                credentials: "same-origin",
                cache: "no-store",
            });
            if (!response.ok) throw new Error("Unable to load your session.");
            session.value = await response.json();
            return session.value;
        } catch (error) {
            session.value = { authenticated: false };
            throw error;
        }
    }
    return { session, refresh };
}

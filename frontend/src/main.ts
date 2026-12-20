import { createApp } from "vue";
import App from "./App.vue";
import { router } from "./router";
import { bootstrapCsrf } from "./services/api";
import "./style.css";

async function start(): Promise<void> {
    await bootstrapCsrf();
    createApp(App).use(router).mount("#app");
}

void start().catch(() => {
    document.getElementById("app")!.textContent =
        "Unable to initialize the session. Please reload.";
});

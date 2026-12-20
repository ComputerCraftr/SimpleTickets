import { defineConfig } from "vite";
import vue from "@vitejs/plugin-vue";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig(({ command }) => ({
    base: command === "build" ? "/static/dist/" : "/",
    plugins: [vue(), tailwindcss()],
    build: {
        outDir: "../static/dist",
        emptyOutDir: true,
        manifest: true,
        reportCompressedSize: false,
    },
    server: {
        port: 5173,
        proxy: {
            "/api": {
                target: "http://localhost:3000",
                changeOrigin: true,
            },
            "/auth": {
                target: "http://localhost:3000",
                changeOrigin: true,
            },
        },
    },
}));

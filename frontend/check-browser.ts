// Run only from scripts/check_compose.py against its private, disposable stacks.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import Excel from "exceljs";
import { chromium } from "playwright-core";
import { checkTheme, checkThemeContrast } from "./check-theme.ts";

const origin = new URL(process.argv[2]);
const email = process.env.YESOD_ADMIN_EMAIL;
const password = process.env.YESOD_ADMIN_PASSWORD;
assert(email && password && origin.port);
assert(["127.0.0.1", "tickets.example.test"].includes(origin.hostname));
const browser = await chromium.launch({
    ...(process.env.CHROMIUM_PATH
        ? { executablePath: process.env.CHROMIUM_PATH }
        : { channel: "chrome" }),
    args: ["--no-proxy-server", "--host-resolver-rules=MAP tickets.example.test 127.0.0.1"],
});
try {
    // The test CA is independently checked by curl in the Compose test.
    const page = await browser.newPage({
        baseURL: origin.href,
        ignoreHTTPSErrors: true,
        locale: "en-US",
    });
    page.setDefaultTimeout(15000);
    const errors: string[] = [];
    page.on("pageerror", (error) => errors.push(error.message));
    const bootstrap = page.waitForResponse("**/api/csrf");
    await page.goto("/tickets");
    assert.equal((await bootstrap).status(), 200);
    await page.waitForURL("**/login");
    await page.getByLabel("Email").fill(email);
    await page.getByLabel("Password").fill(password);
    const login = page.waitForResponse("**/api/auth/login");
    await page.getByRole("button", { name: "Sign in" }).click();
    const response = await login;
    assert.equal(response.status(), 200);
    assert(response.request().headers()["x-xsrf-token"]);
    await page.waitForURL("**/tickets");
    if (origin.protocol === "https:") {
        const status = await page.evaluate(async () => {
            const cookie = document.cookie
                .split("; ")
                .find((value) => value.startsWith("XSRF-TOKEN="));
            if (!cookie) throw new Error("Missing browser CSRF cookie");
            const result = await fetch("/api/tickets", {
                method: "POST",
                headers: {
                    "Content-Type": "application/json",
                    "X-XSRF-Token": decodeURIComponent(cookie.slice("XSRF-TOKEN=".length)),
                },
                body: JSON.stringify({ subject: "Disposable Compose verification ticket" }),
            });
            return result.status;
        });
        assert.equal(status, 201);
    }
    await page.getByRole("link", { name: "Statistics Calendar" }).click();
    await page.waitForURL("**/calendar");
    await page.reload();
    await page.getByRole("button", { name: "Sign out" }).waitFor();
    assert.equal(new URL(page.url()).pathname, "/calendar");
    await page.getByRole("link", { name: "Inventory" }).click();
    await page.waitForURL("**/inventory");
    await checkTheme(page);
    if (process.env.SIMPLETICKETS_SCALE_TEST === "1") {
        await page.getByRole("button", { name: "Reports", exact: true }).click();
        await page.getByLabel("Period").selectOption("Custom");
        await page.getByLabel("From", { exact: true }).fill("2025-01-01");
        await page.getByLabel("Through").fill("2025-01-31");
        await page.getByLabel("Asset tag or name").fill("SCALE-");
        const summary = page.waitForResponse((r) => r.url().includes("/api/reports/depreciation"));
        await page.getByRole("button", { name: "Run report" }).click();
        const response = await summary;
        const raw = await response.body();
        assert(raw.length < 100_000, "Summary response exceeds 100 KB");
        const data = JSON.parse(raw.toString()) as {
            snapshot: string;
            total: number;
            items: {
                currency: string;
                count: number;
                updated: { period: number; closing: number };
            }[];
        };
        assert.equal(data.total, 2);
        assert.equal(data.items.length, 2);
        assert.deepEqual(data.items.map((item) => item.currency).sort(), ["EUR", "USD"]);
        for (const item of data.items) {
            assert.equal(item.count, 5000);
            assert.equal(item.updated.period, 155000000);
            assert.equal(item.updated.closing, 1670000000);
        }
        const drill = page.waitForResponse((r) => r.url().includes("detail="));
        await page.getByRole("button", { name: /USD/ }).first().click();
        const result = await drill;
        const detailBody = await result.body();
        assert(detailBody.length < 100_000, "Detail response exceeds 100 KB");
        const details = JSON.parse(detailBody.toString()) as { total: number; items: unknown[] };
        await checkThemeContrast(page);
        assert.equal(details.total, 5000);
        assert(details.items.length <= 20);
        assert((await page.locator("tbody tr").count()) <= 60);
        const cdp = await page.context().newCDPSession(page);
        await cdp.send("Performance.enable");
        const metric = async () =>
            (await cdp.send("Performance.getMetrics")).metrics.find(
                (m) => m.name === "JSHeapUsedSize",
            )?.value ?? 0;
        await cdp.send("HeapProfiler.collectGarbage");
        const before = await metric();
        for (let cycle = 0; cycle < 3; cycle++) {
            for (const name of ["Next", "Previous"]) {
                const finished = page.waitForResponse(
                    (r) => r.url().includes("detail=") && r.url().includes("page="),
                );
                await page.getByRole("button", { name, exact: true }).click();
                await finished;
                await page
                    .getByText(name === "Next" ? "Page 2" : "Page 1", { exact: false })
                    .first()
                    .waitFor();
                assert((await page.locator("tbody tr").count()) <= 60);
            }
        }
        await cdp.send("HeapProfiler.collectGarbage");
        const after = await metric();
        assert(after - before < 32 * 1024 * 1024, "Repeated pagination retained over 32 MB");
        await cdp.detach();
        const full = await page.evaluate(async (snapshot) => {
            const report = new URL(
                performance
                    .getEntriesByType("resource")
                    .map((e) => e.name)
                    .find(
                        (n) => n.includes("/api/reports/depreciation") && !n.includes("detail="),
                    )!,
            );
            report.searchParams.set("snapshot", snapshot);
            report.searchParams.set("export", "csv");
            return (await fetch(report, { credentials: "same-origin" })).status;
        }, data.snapshot);
        assert.equal(full, 413);
        await page.getByLabel("From", { exact: true }).fill("2025-02-01");
        await page.getByRole("button", { name: "Run report" }).click();
        await page.getByRole("alert").waitFor();
        await checkThemeContrast(page);
        console.log(
            `Scale report passed. Summary ${raw.length} bytes, detail ${detailBody.length} bytes, ${details.items.length} rendered assets. Heap delta ${after - before} bytes.`,
        );
    } else {
        const click = (name: string) => page.getByRole("button", { name, exact: true }).click();
        const saved = async (name: string) => {
            const result = page.waitForResponse(
                (r) =>
                    r.url().includes("/api/") && ["POST", "PATCH"].includes(r.request().method()),
            );
            await click(name);
            const response = await result;
            assert.equal(response.status(), 200, await response.text());
            await page
                .getByRole("button", { name: "Settings", exact: true, disabled: false })
                .waitFor();
        };
        await click("Settings");
        await page.getByLabel("Company currency").fill("USD");
        await saved("Set currency");
        await page.getByLabel("New category").fill("Laptops");
        await saved("Add category");
        await page.getByRole("combobox", { name: /^Category/ }).selectOption({ label: "Laptops" });
        await page.getByLabel("Useful life in days").fill("365");
        await page.getByLabel("Residual value").fill("0");
        await saved("Save defaults");
        await click("Add asset");
        await page.getByLabel("Asset tag").fill("LT-0001");
        await page.getByLabel("Name", { exact: true }).fill("Demo laptop");
        await page.getByRole("combobox", { name: /^Category/ }).selectOption({ label: "Laptops" });
        await page.getByRole("combobox", { name: /^Site/ }).selectOption({ label: "Headquarters" });
        await saved("Register asset");
        await page
            .getByRole("combobox", { name: /^Destination/ })
            .selectOption({ label: "North Campus" });
        await saved("Complete transfer");
        await click("Finance queue");
        await page.getByRole("button", { name: /LT-0001/ }).click();
        await page.getByLabel("In service").fill(new Date().toISOString().slice(0, 10));
        await page.getByLabel("Acquisition cost").fill("3650");
        await saved("Save financial details");
        await page.getByText(/Accumulated depreciation/).waitFor();
        await click("Reports");
        await click("Run report");
        await page.getByText(/3,640/).first().waitFor();
        for (const format of ["CSV", "XLSX", "PDF"]) {
            const file = page.waitForEvent("download");
            await click("Export " + format);
            const result = await file;
            assert.equal(await result.failure(), null);
            assert(result.suggestedFilename().endsWith("." + format.toLowerCase()));
            const path = await result.path();
            assert(path);
            if (format === "CSV") {
                const content = await readFile(path, "utf8");
                assert(
                    content.includes("LT-0001") &&
                        content.includes("USD") &&
                        content.includes("3640"),
                );
            } else if (format === "XLSX") {
                const workbook = new Excel.Workbook();
                await workbook.xlsx.readFile(path);
                const content = JSON.stringify(workbook.getWorksheet(1)?.getSheetValues());
                assert(
                    content.includes("LT-0001") &&
                        content.includes("USD") &&
                        content.includes("3640"),
                );
            } else {
                const content = await readFile(path, "latin1");
                assert(
                    content.includes("LT-0001") &&
                        content.includes("USD") &&
                        content.includes("3640"),
                );
            }
        }
        const denied = await page.evaluate(async () => {
            const result = await fetch("/api/auth/logout", { method: "POST" });
            return result.status;
        });
        assert.equal(denied, 403);
        const logout = page.waitForResponse("**/api/auth/logout");
        await page.getByRole("button", { name: "Sign out" }).click();
        assert.equal((await logout).status(), 204);
        await page.waitForURL("**/login");
        await page.route("**/api/csrf", (route) => route.fulfill({ status: 503 }));
        await page.reload();
        await page.getByText("Unable to initialize the session.", { exact: false }).waitFor();
        assert.equal(await page.locator("form").count(), 0);
        assert.deepEqual(errors, []);
        console.log(
            "Chrome passed login, navigation, reload, CSRF rejection, logout and bootstrap failure",
        );
    }
} finally {
    await browser.close();
}

// Run only from scripts/check_compose.py against its private, disposable stacks.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import Excel from "exceljs";
import sharp from "sharp";
import { reportPage, reportPageSize } from "./src/services/inventoryContracts.ts";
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
    args: [
        // The disposable Compose project only publishes random loopback TCP ports.
        "--disable-quic",
        "--no-proxy-server",
        "--host-resolver-rules=MAP tickets.example.test 127.0.0.1",
    ],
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
    if (process.env.SIMPLETICKETS_SCALE_TEST !== "1") {
        await page.getByRole("button", { name: "New Ticket", exact: true }).click();
        await page.locator("#createSubject").fill("Disposable Compose verification ticket");
        for (const id of ["createSite", "createInbox", "createPriority", "createType"]) {
            await page.locator("#" + id).selectOption({ index: 1 });
        }
        const created = page.waitForResponse(
            (r) => r.request().method() === "POST" && r.url().endsWith("/api/tickets"),
        );
        await page.getByRole("button", { name: "Create Ticket" }).click();
        assert.equal((await created).status(), 201);
        await page.locator("#editTicketPriority").selectOption({ index: 1 });
        await page.locator("#editTicketStatus").selectOption({ index: 0 });
        await page.getByRole("button", { name: "Save Changes" }).click();
        await page.getByText("Ticket details updated.").first().waitFor();
        await page.locator("#replyType").selectOption("Message");
        await page.locator("#replyStatus").selectOption("");
        await page.locator("#replyBody").fill("Disposable ticket response");
        await page.getByRole("button", { name: "Post Response" }).click();
        await page.getByText("Response added.").first().waitFor();

        await page.getByRole("link", { name: "Profile", exact: true }).click();
        await page.waitForURL("**/profile");
        const sun = page.getByRole("button", { name: "Sun", exact: true });
        await page.getByRole("button", { name: "Sun", disabled: false }).waitFor();
        await sun.focus();
        const choice = page.waitForResponse(
            (r) => r.request().method() === "PATCH" && r.url().endsWith("/api/avatar"),
        );
        await page.keyboard.press("Space");
        assert.equal((await choice).status(), 200);
        await page.getByRole("button", { name: "Sun", pressed: true }).waitFor();
        await page.reload();
        await page.getByRole("button", { name: "Sun", pressed: true }).waitFor();
        await checkThemeContrast(page);
        const upload = page.locator('input[type="file"]');
        for (const format of ["jpeg", "png"] as const) {
            const source = await sharp({
                create: {
                    width: 96,
                    height: 64,
                    channels: 3,
                    background: format === "jpeg" ? "#168155" : "#6133aa",
                },
            })
                .toFormat(format)
                .withMetadata()
                .toBuffer();
            const preview = page.waitForResponse((r) => r.url().includes("/api/avatar/image"));
            await upload.setInputFiles({
                name: "sample." + format,
                mimeType: "image/" + format,
                buffer: source,
            });
            const image = await preview;
            assert.equal(image.status(), 200);
            assert.match(image.headers()["content-type"] ?? "", /^image\/png/);
            assert.match(image.headers()["x-content-type-options"] ?? "", /nosniff/);
            assert.match(image.headers()["cache-control"] ?? "", /no-store/);
            const bytes = await image.body();
            assert(bytes.length <= 256 * 1024);
            const meta = await sharp(bytes).metadata();
            assert.deepEqual(
                [meta.format, meta.width, meta.height, meta.exif],
                ["png", 256, 256, undefined],
            );
            const { data } = await sharp(bytes)
                .removeAlpha()
                .raw()
                .toBuffer({ resolveWithObject: true });
            assert(format === "jpeg" ? data[1]! > data[2]! : data[2]! > data[1]!);
        }
        const reset = page.waitForResponse(
            (r) => r.request().method() === "DELETE" && r.url().endsWith("/api/avatar"),
        );
        await page.getByRole("button", { name: "Remove avatar" }).click();
        assert.equal((await reset).status(), 200);
        await page.locator('main img[src*="/api/avatar/image"]').waitFor({ state: "detached" });
        await page.reload();
        await page.getByRole("button", { name: "Sun", disabled: false }).waitFor();
        assert.equal(await page.getByRole("button", { pressed: true }).count(), 0);
        assert.equal(await page.locator('img[src*="/api/avatar/image"]').count(), 0);
        if (origin.protocol === "http:") {
            await page.getByRole("link", { name: "Administration" }).click();
            await page.getByRole("tab", { name: "Accounts", exact: true }).click();
            await page
                .getByRole("button", { name: /^Role history for/ })
                .first()
                .click();
            const roles = page.getByRole("region", { name: /^Role history for/ });
            await roles.getByText(/Admin .*Current/).waitFor();
            const day = new Date().toISOString().slice(0, 10);
            await page.getByLabel("Roles from").fill(day);
            await page.getByLabel("Roles through").fill(day);
            const filtered = page.waitForResponse(
                (r) => r.url().includes("/memberships?") && r.url().includes("start="),
            );
            await page.getByRole("button", { name: "Filter roles" }).click();
            assert.equal((await filtered).status(), 200);
            await roles.getByText(/Admin .*Current/).waitFor();
        }
        console.log("Private profile passed preset, replacement, processed PNG and reset checks");
    }
    await page.getByRole("link", { name: "Statistics Calendar" }).click();
    await page.waitForURL("**/calendar");
    await page.reload();
    await page.getByRole("button", { name: "Sign out" }).waitFor();
    assert.equal(new URL(page.url()).pathname, "/calendar");
    await page.getByRole("link", { name: "Inventory" }).click();
    await page.waitForURL("**/inventory");
    // Exercise reload and preference changes once per stack. The large fixture
    // has its own contrast checks on the populated report and error state.
    if (process.env.SIMPLETICKETS_SCALE_TEST !== "1") await checkTheme(page);
    // Fixtures have no embedded separators. Check each detail and group total
    // for both report versions, across the actual browser downloads.
    async function verifyDownloads(
        tags: string[],
        currencies: string[],
        charge: number,
        closing: number,
    ) {
        for (const format of ["CSV", "XLSX", "PDF"]) {
            const file = page.waitForEvent("download");
            await page.getByRole("button", { name: "Export " + format, exact: true }).click();
            const result = await file;
            assert.equal(await result.failure(), null);
            assert(result.suggestedFilename().endsWith("." + format.toLowerCase()));
            const path = await result.path();
            assert(path);
            let rows: string[][];
            if (format === "CSV") {
                rows = (await readFile(path, "utf8"))
                    .trimEnd()
                    .split("\r\n")
                    .slice(1)
                    .map((line) => line.split(",").map((v) => v.replace(/^"|"$/g, "")));
            } else if (format === "XLSX") {
                const workbook = new Excel.Workbook();
                await workbook.xlsx.readFile(path);
                const sheet = workbook.getWorksheet(1)!;
                rows = Array.from({ length: sheet.rowCount - 1 }, (_, i) =>
                    Array.from({ length: 16 }, (_, k) => sheet.getCell(i + 2, k + 1).text),
                );
            } else {
                const pdf = await readFile(path, "latin1");
                const cells = Array.from(pdf.matchAll(/\(([^\n]*)\) Tj/g), (m) => m[1]!);
                const expected = tags.length * 4;
                assert.equal(cells.filter((v) => v === "Total").length, tags.length * 2);
                for (const tag of tags)
                    assert.equal(
                        cells.filter((v) => v.includes(tag + " ") || v.endsWith(tag)).length,
                        2,
                    );
                for (const currency of currencies)
                    assert.equal(cells.filter((v) => v === currency).length, 4);
                for (const value of ["original", "updated"])
                    assert.equal(cells.filter((v) => v === value).length, expected / 2);
                assert.equal(cells.filter((v) => v === String(closing)).length, expected);
                assert.equal(cells.filter((v) => v === String(charge)).length, expected * 2);
                continue;
            }
            assert.equal(rows.length, tags.length * 4);
            for (const [i, tag] of tags.entries()) {
                for (const version of ["original", "updated"]) {
                    const pair = rows.filter((r) => r[4] === currencies[i] && r[5] === version);
                    assert.equal(pair.length, 2);
                    assert.equal(pair[0]![1], "Total");
                    assert(pair[1]![1]!.includes(tag + " "));
                    for (const row of pair) {
                        assert.equal(row[6], "3650");
                        assert.equal(row[8], String(charge));
                        assert.equal(row[11], String(closing));
                    }
                }
            }
        }
    }
    if (process.env.SIMPLETICKETS_SCALE_TEST === "1") {
        await page.getByRole("button", { name: "Reports", exact: true }).click();
        await page.getByLabel("Period").selectOption("Custom");
        await page.getByLabel("From", { exact: true }).fill("2025-01-01");
        await page.getByLabel("Through").fill("2025-01-31");
        await page.getByLabel("Asset tag or name").fill("SCALE-");
        const summary = page.waitForRequest((r) => r.url().includes("/api/reports/depreciation"));
        await page.getByRole("button", { name: "Run report" }).click();
        const request = await summary;
        const response = await request.response();
        assert(response, request.failure()?.errorText ?? "Summary request failed");
        assert.equal(response.status(), 200);
        const raw = await response.body();
        assert(raw.length < 100_000, "Summary response exceeds 100 KB");
        const payload: unknown = JSON.parse(raw.toString());
        const data = reportPage("company", false).parse(payload);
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
        const detailPayload: unknown = JSON.parse(detailBody.toString());
        const details = reportPage("company", true).parse(detailPayload);
        await checkThemeContrast(page);
        assert.equal(details.total, 5000);
        assert.equal(details.items.length, reportPageSize);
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
        await page.getByLabel("Asset tag or name").fill("SCALE-1000");
        await page.getByRole("button", { name: "Run report" }).click();
        await page.getByText(/3,340/).first().waitFor();
        await verifyDownloads(["SCALE-1000", "SCALE-10000"], ["USD", "EUR"], 310, 3340);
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
        const day = new Date().toISOString().slice(0, 10);
        await page.getByLabel("History from").fill(day);
        await page.getByLabel("History through").fill(day);
        const filtered = page.waitForResponse((r) => r.url().includes("/history?start="));
        await click("Filter history");
        assert.equal((await filtered).status(), 200);
        await page
            .locator("ol li")
            .filter({ hasText: "accept" })
            .filter({ hasText: "Admin" })
            .waitFor();
        await click("Reports");
        await click("Run report");
        await page.getByText(/3,640/).first().waitFor();
        await verifyDownloads(["LT-0001"], ["USD"], 10, 3640);
        await page.getByLabel("Period").selectOption("Custom");
        await page.getByLabel("Through").fill("2025-01-01");
        for (const [from, status] of [
            ["2023-01-01", 200],
            ["2022-12-31", 400],
        ] as const) {
            await page.getByLabel("From", { exact: true }).fill(from);
            const report = page.waitForResponse((r) =>
                r.url().includes("/api/reports/depreciation"),
            );
            await click("Run report");
            assert.equal((await report).status(), status);
        }
        await page.getByRole("alert").filter({ hasText: "731 days" }).waitFor();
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

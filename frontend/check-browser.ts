// Run only from scripts/check_compose.py against its private, disposable stacks.
import assert from "node:assert/strict";
import { chromium } from "playwright-core";

const origin = new URL(process.argv[2]);
const email = process.env.YESOD_ADMIN_EMAIL;
const password = process.env.YESOD_ADMIN_PASSWORD;
assert(email && password && origin.port);
assert(["127.0.0.1", "tickets.example.test"].includes(origin.hostname));
const browser = await chromium.launch({
    channel: "chrome",
    args: ["--no-proxy-server", "--host-resolver-rules=MAP tickets.example.test 127.0.0.1"],
});
try {
    // The test CA is independently checked by curl in the Compose test.
    const page = await browser.newPage({ baseURL: origin.href, ignoreHTTPSErrors: true });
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
} finally {
    await browser.close();
}

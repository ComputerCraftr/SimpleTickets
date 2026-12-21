import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import type { Page } from "playwright-core";

export async function checkTheme(page: Page): Promise<void> {
    const root = page.locator("html");
    const select = page.getByLabel("Theme");
    const originalPath = new URL(page.url()).pathname;
    const ready = async () => {
        await page.getByRole("heading", { name: "Inventory", exact: true }).waitFor();
        assert.equal(new URL(page.url()).pathname, originalPath);
    };
    await ready();
    await page.evaluate(() => localStorage.setItem("simple-tickets-theme", "invalid"));
    await page.reload();
    await select.waitFor();
    await ready();
    assert.equal(await select.inputValue(), "system");
    await select.selectOption("system");
    await page.emulateMedia({ colorScheme: "dark" });
    await root.waitFor({ state: "attached" });
    await page.waitForFunction(() => document.documentElement.dataset.theme === "dark");
    await page.reload();
    await select.waitFor();
    await ready();
    assert.equal(await select.inputValue(), "system");
    await page.emulateMedia({ colorScheme: "light" });
    await page.waitForFunction(() => document.documentElement.dataset.theme === "light");
    await select.focus();
    await page.keyboard.press("End");
    await page.keyboard.press("Enter");
    assert.equal(await select.inputValue(), "dark");
    await page.reload();
    await select.waitFor();
    await ready();
    assert.equal(await select.inputValue(), "dark");
    assert.equal(await root.getAttribute("data-theme"), "dark");
    await select.selectOption("system");
    assert.equal(await root.getAttribute("data-theme"), "light");
    await checkThemeContrast(page);
}

export async function checkThemeContrast(page: Page): Promise<void> {
    const select = page.getByLabel("Theme");
    const axeSource = await readFile(
        new URL("./node_modules/axe-core/axe.min.js", import.meta.url),
        "utf8",
    );
    if (!(await page.evaluate(() => "axe" in window))) await page.evaluate(axeSource);
    for (const mode of ["light", "dark"]) {
        await select.selectOption(mode);
        await page.waitForTimeout(400);
        await select.focus();
        await page.keyboard.press("Tab");
        await page.keyboard.press("Shift+Tab");
        const controls = await select.evaluate((element) => {
            const style = getComputedStyle(element);
            const rgb = (value: string) => {
                const context = document.createElement("canvas").getContext("2d")!;
                context.fillStyle = value;
                context.fillRect(0, 0, 1, 1);
                return Array.from(context.getImageData(0, 0, 1, 1).data).slice(0, 3);
            };
            const luminance = (value: string) =>
                rgb(value)
                    .map((n) => n / 255)
                    .map((n) => (n <= 0.04045 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4))
                    .reduce((sum, n, index) => sum + n * [0.2126, 0.7152, 0.0722][index]!, 0);
            const ratio = (a: string, b: string) => {
                const x = luminance(a),
                    y = luminance(b);
                return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
            };
            return {
                boundary: ratio(style.borderColor, style.backgroundColor),
                focus: ratio(
                    style.outlineColor,
                    getComputedStyle(element.closest("header")!).backgroundColor,
                ),
                outline: style.outlineColor,
                background: getComputedStyle(element.closest("header")!).backgroundColor,
                width: style.outlineWidth,
            };
        });
        assert(controls.boundary >= 3, `Control boundary contrast ${mode}: ${controls.boundary}`);
        assert(
            controls.focus >= 3 && parseFloat(controls.width) >= 2,
            `Focus contrast ${mode}: ${JSON.stringify(controls)}`,
        );
        await page.waitForTimeout(400);
        const violations = await page.evaluate(async () => {
            const axe = (
                window as unknown as {
                    axe: {
                        run: (
                            root: Document,
                            options: object,
                        ) => Promise<{ violations: { id: string; nodes: { html: string }[] }[] }>;
                    };
                }
            ).axe;
            const result = await axe.run(document, {
                runOnly: { type: "rule", values: ["color-contrast"] },
            });
            return result.violations.map((v) => ({ id: v.id, nodes: v.nodes.map((n) => n.html) }));
        });
        assert.deepEqual(violations, [], `Color contrast failures in ${mode} mode`);
    }
    await select.selectOption("system");
}

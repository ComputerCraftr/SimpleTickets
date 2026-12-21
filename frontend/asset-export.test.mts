import Excel from "exceljs";
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const header = Array.from({ length: 16 }, (_, index) => `Field ${index}`);
const row = [
    "HQ",
    "Asset",
    "2025-01-01",
    "2025-01-31",
    "USD",
    "updated",
    "365000",
    null,
    "31000",
    "31000",
    "0",
    "334000",
    "0",
    "0",
    0,
    "",
];
test("export worker validates payloads and writes each format", async () => {
    const dir = mkdtempSync(join(tmpdir(), "asset-export-test-"));
    const input = join(dir, "input.json");
    const output = join(dir, "output");
    const run = (format: string, data: unknown) => {
        writeFileSync(input, JSON.stringify(data));
        return spawnSync(
            process.execPath,
            [
                "--max-old-space-size=128",
                join(import.meta.dirname, "asset-export.mts"),
                format,
                input,
                output,
            ],
            { encoding: "utf8" },
        );
    };
    try {
        for (const format of ["csv", "xlsx", "pdf"]) {
            const result = run(format, [header, row]);
            assert.equal(result.status, 0, result.stderr);
            assert.ok(readFileSync(output).length > 100);
        }
        assert.match(readFileSync(output, "latin1"), /3340/);
        // Exercise the streaming archive writer up to the XLSX row budget.
        const rows = Array.from({ length: 2000 }, (_, i) => [
            row[0],
            `Asset ${i}`,
            ...row.slice(2),
        ]);
        const result = run("xlsx", [header, ...rows]);
        assert.equal(result.status, 0, result.stderr);
        const workbook = new Excel.Workbook();
        await workbook.xlsx.readFile(output);
        const sheet = workbook.getWorksheet("Depreciation");
        assert(sheet);
        assert.equal(sheet.rowCount, rows.length + 1);
        assert.equal(sheet.getCell("B2").value, "Asset 0");
        assert.equal(sheet.getCell("B2001").value, "Asset 1999");
        assert.equal(sheet.getCell("E2001").value, "USD");
        assert.equal(sheet.getCell("L2001").value, 3340);
        for (const malformed of [
            null,
            [],
            [header, ["short"]],
            [header, [...row.slice(0, 6), "NaN", ...row.slice(7)]],
            [header, [...row.slice(0, 4), "bad", ...row.slice(5)]],
            [header, [...row.slice(0, 14), {}, ""]],
        ]) {
            assert.notEqual(run("csv", malformed).status, 0);
        }
        assert.notEqual(run("pdf", [header, ...Array.from({ length: 301 }, () => row)]).status, 0);
        assert.notEqual(run("csv", [header, ...Array.from({ length: 2001 }, () => row)]).status, 0);
        assert.notEqual(run("csv", [header, [...row.slice(0, 15), "x".repeat(1048576)]]).status, 0);
        assert.notEqual(run("unsupported", [header, row]).status, 0);
        assert.equal(run("csv", [header, [...row.slice(0, 4), "", ...row.slice(5)]]).status, 0);
    } finally {
        rmSync(dir, { recursive: true, force: true });
    }
});

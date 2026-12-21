import * as fs from "node:fs";

type Cell = string | number | null;
const [format, input, output] = process.argv.slice(2);
if (!format || !["csv", "xlsx", "pdf"].includes(format) || !input || !output || input === output)
    throw new Error("Invalid export arguments");
if (fs.statSync(input).size > 1048576) throw new Error("Input is too large");
const raw: unknown = JSON.parse(fs.readFileSync(input, "utf8"));
if (!Array.isArray(raw) || raw.length < 1 || raw.length > (format === "pdf" ? 301 : 2001))
    throw new Error("Invalid report size");
const rows: Cell[][] = (raw as unknown[]).map((value, index) => {
    if (!Array.isArray(value) || value.length !== 16) throw new Error("Invalid report row");
    const row: unknown[] = value;
    if (
        row.some(
            (v) =>
                v !== null &&
                typeof v !== "string" &&
                !(typeof v === "number" && Number.isSafeInteger(v)),
        )
    )
        throw new Error("Invalid cell");
    if (index === 0) {
        if (row.some((v) => typeof v !== "string")) throw new Error("Invalid header");
        return row as string[];
    }
    if (
        row.slice(0, 6).some((v) => typeof v !== "string") ||
        typeof row[14] !== "number" ||
        typeof row[15] !== "string"
    )
        throw new Error("Invalid report fields");
    const currency = row[4];
    if (typeof currency !== "string" || (currency !== "" && !/^[A-Z]{3}$/.test(currency)))
        throw new Error("Invalid currency");
    const digits = currency
        ? new Intl.NumberFormat("en", { style: "currency", currency }).resolvedOptions()
              .maximumFractionDigits
        : 2;
    const scale = 10 ** (digits ?? 2);
    return row.map((v, i) => {
        if (i < 6 || i > 13) return v as Cell;
        if (v === null) return null;
        if (typeof v !== "string" || !/^-?\d+$/.test(v)) throw new Error("Invalid amount");
        const minor = Number(v),
            major = minor / scale;
        if (!Number.isSafeInteger(minor) || Math.round(major * scale) !== minor)
            throw new Error("Invalid amount precision");
        return major;
    });
});
const safe = (v: string) => (/^\s*[=+\-@]/.test(v) ? "'" + v : v);
async function main() {
    if (format === "csv") {
        const stream = fs.createWriteStream(output!, { flags: "w", mode: 0o600 });
        for (const row of rows) {
            const line =
                row
                    .map((v) =>
                        typeof v === "number"
                            ? String(v)
                            : '"' + safe(v ?? "").replaceAll('"', '""') + '"',
                    )
                    .join(",") + "\r\n";
            if (!stream.write(line))
                await new Promise<void>((resolve) => stream.once("drain", resolve));
        }
        await new Promise<void>((resolve, reject) => {
            stream.on("error", reject);
            stream.end(resolve);
        });
    } else if (format === "xlsx") {
        const { default: Excel } = await import("exceljs");
        const workbook = new Excel.stream.xlsx.WorkbookWriter({
            filename: output!,
            useSharedStrings: false,
            useStyles: false,
        });
        const sheet = workbook.addWorksheet("Depreciation", {
            views: [{ state: "frozen", ySplit: 1 }],
        });
        for (const row of rows)
            sheet.addRow(row.map((v) => (typeof v === "number" ? v : safe(v ?? "")))).commit();
        sheet.commit();
        await workbook.commit();
    } else {
        const { jsPDF } = await import("jspdf");
        const { autoTable } = await import("jspdf-autotable");
        const pdf = new jsPDF({ orientation: "landscape", format: "a3", compress: false });
        autoTable(pdf, {
            head: [rows[0]!],
            body: rows.slice(1),
            styles: { fontSize: 8 },
            showHead: "everyPage",
        });
        fs.writeFileSync(output!, Buffer.from(pdf.output("arraybuffer")), { mode: 0o600 });
    }
    if (fs.statSync(output!).size > 8 * 1024 * 1024) throw new Error("Report output is too large");
}
main().catch((error: unknown) => {
    console.error(error instanceof Error ? error.message : "Export failed");
    process.exitCode = 1;
});

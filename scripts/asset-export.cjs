"use strict";
const fs = require("node:fs");
const [format, input, output] = process.argv.slice(2);
const raw = JSON.parse(fs.readFileSync(input, "utf8"));
if (!Array.isArray(raw) || raw.length > (format === "pdf" ? 301 : 2001))
    throw new Error("Report is too large");
const rows = raw.map((row, index) => {
    if (index === 0) return row;
    const currency = row[4];
    const digits = currency
        ? new Intl.NumberFormat("en", { style: "currency", currency }).resolvedOptions()
              .maximumFractionDigits
        : 2;
    const scale = 10 ** digits;
    return row.map((v, i) => {
        if (i < 6 || i > 13 || v === null) return v;
        if (typeof v !== "string" || !/^-?\d+$/.test(v)) throw new Error("Invalid amount");
        const minor = Number(v);
        if (!Number.isSafeInteger(minor)) throw new Error("Amount exceeds safe numeric precision");
        const major = minor / scale;
        if (Math.round(major * scale) !== minor)
            throw new Error("Amount cannot be represented accurately");
        return major;
    });
});
const safe = (v) => (typeof v === "string" && /^\s*[=+\-@]/.test(v) ? "'" + v : v);
(async () => {
    if (format === "csv") {
        const stream = fs.createWriteStream(output, { flags: "w", mode: 0o600 });
        for (const row of rows) {
            const line =
                row
                    .map((v) =>
                        typeof v === "number"
                            ? String(v)
                            : '"' + String(safe(v ?? "")).replaceAll('"', '""') + '"',
                    )
                    .join(",") + "\r\n";
            if (!stream.write(line)) await new Promise((resolve) => stream.once("drain", resolve));
        }
        await new Promise((resolve, reject) => {
            stream.on("error", reject);
            stream.end(resolve);
        });
    } else if (format === "xlsx") {
        const Excel = require("exceljs");
        const workbook = new Excel.stream.xlsx.WorkbookWriter({
            filename: output,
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
    } else if (format === "pdf") {
        const { jsPDF } = require("jspdf");
        const { autoTable } = require("jspdf-autotable");
        const pdf = new jsPDF({ orientation: "landscape", format: "a3", compress: false });
        autoTable(pdf, {
            head: [rows[0]],
            body: rows.slice(1),
            styles: { fontSize: 8 },
            showHead: "everyPage",
        });
        fs.writeFileSync(output, Buffer.from(pdf.output("arraybuffer")), { mode: 0o600 });
    } else throw new Error("Unknown format");
    if (fs.statSync(output).size > 8 * 1024 * 1024) throw new Error("Report output is too large");
})().catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
});

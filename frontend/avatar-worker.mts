import sharp from "sharp";
import { readFile, writeFile } from "node:fs/promises";

// Files are created by the server in its private temporary directory.
const [input, output] = process.argv.slice(2);
if (!input || !output || process.argv.length !== 4) process.exit(1);
const bytes = await readFile(input);
if (bytes.length === 0 || bytes.length > 1024 * 1024) process.exit(1);
const png = bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
const jpeg = bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
if (!png && !jpeg) process.exit(1);
sharp.concurrency(1);
const image = sharp(bytes, {
    limitInputPixels: 4_194_304,
    failOn: "warning",
    sequentialRead: true,
});
const meta = await image.metadata();
if (
    meta.format !== (png ? "png" : "jpeg") ||
    !meta.width ||
    !meta.height ||
    meta.width > 2048 ||
    meta.height > 2048 ||
    (meta.pages ?? 1) !== 1
)
    process.exit(1);
const result = await image.rotate().resize(256, 256, { fit: "cover" }).png().toBuffer();
if (result.length > 256 * 1024) process.exit(1);
await writeFile(output, result, { flag: "w", mode: 0o600 });

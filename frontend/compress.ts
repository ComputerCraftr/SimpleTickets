import { readdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import {
    brotliCompressSync,
    brotliDecompressSync,
    constants,
    gzipSync,
    gunzipSync,
} from "node:zlib";

const assets = "../static/dist/assets";
for (const entry of await readdir(assets, { withFileTypes: true })) {
    if (!entry.isFile() || !/-[A-Za-z0-9_-]{8}\.(?:js|css|svg|json|txt)$/.test(entry.name)) {
        continue;
    }
    const file = join(assets, entry.name);
    const original = await readFile(file);
    const gzip = gzipSync(original, { level: 9 });
    const brotli = brotliCompressSync(original, {
        params: { [constants.BROTLI_PARAM_QUALITY]: 11 },
    });
    if (!gunzipSync(gzip).equals(original) || !brotliDecompressSync(brotli).equals(original)) {
        throw new Error(`Compressed asset verification failed for ${entry.name}`);
    }
    await Promise.all([writeFile(`${file}.gz`, gzip), writeFile(`${file}.br`, brotli)]);
}

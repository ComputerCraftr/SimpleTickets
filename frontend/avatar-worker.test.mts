import { strict as assert } from "node:assert";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";
import { test } from "node:test";
import sharp from "sharp";

test("re-encodes supported images and rejects unsupported content", async () => {
    const dir = await mkdtemp(join(tmpdir(), "avatar-test-"));
    try {
        const input = join(dir, "input");
        const output = join(dir, "output");
        const run = () =>
            spawnSync(process.execPath, [
                new URL("./avatar-worker.mts", import.meta.url).pathname,
                input,
                output,
            ]);
        await writeFile(
            input,
            await sharp({ create: { width: 8, height: 8, channels: 3, background: "#336699" } })
                .jpeg()
                .withMetadata()
                .toBuffer(),
        );
        assert.equal(run().status, 0);
        const metadata = await sharp(await readFile(output)).metadata();
        assert.equal(metadata.format, "png");
        assert.equal(metadata.width, 256);
        assert.equal(metadata.height, 256);
        assert.equal(metadata.exif, undefined);
        await writeFile(
            input,
            await sharp({ create: { width: 9, height: 9, channels: 3, background: "#fff" } })
                .png()
                .toBuffer(),
        );
        assert.equal(run().status, 0);
        await writeFile(
            input,
            await sharp({ create: { width: 2049, height: 1, channels: 3, background: "#fff" } })
                .png()
                .toBuffer(),
        );
        assert.notEqual(run().status, 0);
        await writeFile(input, Buffer.alloc(1024 * 1024 + 1));
        assert.notEqual(run().status, 0);
        await writeFile(input, '<svg xmlns="http://www.w3.org/2000/svg"/>');
        assert.notEqual(run().status, 0);
    } finally {
        await rm(dir, { recursive: true, force: true });
    }
});

// Only the one-shot development publisher has write access to this volume.
import {
    chmodSync,
    cpSync,
    mkdtempSync,
    readlinkSync,
    renameSync,
    rmSync,
    symlinkSync,
} from "node:fs";
import { basename } from "node:path";

const root = "/publish";
const current = root + "/dist";
const release = mkdtempSync(root + "/release-");
const pending = release + ".link";
let previous: string | undefined;
try {
    try {
        previous = readlinkSync(current);
    } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    }
    cpSync("/app/static/dist", release, { recursive: true });
    chmodSync(release, 0o755);
    symlinkSync(basename(release), pending);
    renameSync(pending, current);
} catch (error) {
    rmSync(pending, { force: true });
    rmSync(release, { recursive: true, force: true });
    throw error;
}
if (previous && /^release-[a-zA-Z0-9]+$/.test(previous)) {
    rmSync(root + "/" + previous, { recursive: true, force: true });
}

import fs from "fs";

function encoding(r) {
    const uri = r.uri;
    if (
        uri.indexOf("/static/dist/assets/") !== 0 ||
        /\.(?:br|gz)$/.test(uri) ||
        uri.indexOf("..") !== -1
    )
        return "";
    const qualities = {};
    const header = r.headersIn["Accept-Encoding"];
    if (header) {
        const entries = header.split(",");
        for (let i = 0; i < entries.length; i++) {
            const parts = entries[i].trim().toLowerCase().split(";");
            const name = parts.shift().trim();
            if (!name) continue;
            let quality = 1;
            for (let j = 0; j < parts.length; j++) {
                const part = parts[j];
                const match = /^\s*q\s*=\s*(0(?:\.\d{0,3})?|1(?:\.0{0,3})?)\s*$/.exec(part);
                if (!match) {
                    quality = 0;
                    break;
                }
                quality = Number(match[1]);
            }
            qualities[name] = quality;
        }
    }
    const quality = (name) =>
        qualities[name] !== undefined
            ? qualities[name]
            : name === "identity"
              ? qualities["*"] === 0
                  ? 0
                  : 0.001
              : qualities["*"] || 0;
    const root = "/srv/www";
    if (!fs.existsSync(root + uri)) return "";
    const choices = [
        { name: "br", suffix: ".br" },
        { name: "gzip", suffix: ".gz" },
        { name: "identity", suffix: "" },
    ].filter(
        (item) =>
            quality(item.name) > 0 && (!item.suffix || fs.existsSync(root + uri + item.suffix)),
    );
    choices.sort((a, b) => quality(b.name) - quality(a.name));
    return choices.length ? choices[0].suffix : "unacceptable";
}

function headers(r) {
    if (
        (r.status !== 200 && r.status !== 206) ||
        !r.variables.asset_encoding ||
        r.variables.asset_encoding === "unacceptable"
    )
        return;
    const path = r.variables.request_uri.split("?")[0];
    const types = {
        js: "application/javascript",
        css: "text/css",
        svg: "image/svg+xml",
        woff2: "font/woff2",
        woff: "font/woff",
        ttf: "font/ttf",
        otf: "font/otf",
        json: "application/json",
        txt: "text/plain",
        avif: "image/avif",
        gif: "image/gif",
        png: "image/png",
        jpg: "image/jpeg",
        jpeg: "image/jpeg",
        webp: "image/webp",
        ico: "image/x-icon",
    };
    const match = /\.([a-zA-Z0-9]+)$/.exec(path);
    r.headersOut["Content-Type"] =
        (match && types[match[1].toLowerCase()]) || "application/octet-stream";
}

export default { encoding, headers };

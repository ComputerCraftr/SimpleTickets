import { z } from "zod";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ApiError, bootstrapCsrf, requestJson } from "./api";

afterEach(() => {
    vi.unstubAllGlobals();
    document.cookie = "X-XSRF-TOKEN=; Max-Age=0; path=/";
    document.cookie = "custom-token=; Max-Age=0; path=/";
    document.head
        .querySelectorAll('meta[name="csrf-header"], meta[name="csrf-cookie"]')
        .forEach((el) => el.remove());
});

describe("bootstrapCsrf", () => {
    it("rejects malformed bootstrap objects", async () => {
        vi.stubGlobal("fetch", vi.fn().mockResolvedValue(Response.json(null)));
        await expect(bootstrapCsrf()).rejects.toThrow("Invalid session bootstrap");
    });

    it("updates existing metadata when the session is initialized again", async () => {
        document.cookie = "custom-token=first; path=/";
        document.cookie = "X-XSRF-TOKEN=second; path=/";
        vi.stubGlobal(
            "fetch",
            vi
                .fn()
                .mockResolvedValueOnce(Response.json({ header: "X-First", cookie: "custom-token" }))
                .mockResolvedValueOnce(
                    Response.json({ header: "X-Second", cookie: "X-XSRF-TOKEN" }),
                ),
        );
        await bootstrapCsrf();
        await bootstrapCsrf();
        for (const [name, content] of [
            ["csrf-header", "X-Second"],
            ["csrf-cookie", "X-XSRF-TOKEN"],
        ]) {
            const tags = document.head.querySelectorAll(`meta[name="${name}"]`);
            expect(tags).toHaveLength(1);
            expect(tags[0].getAttribute("content")).toBe(content);
        }
    });

    it("rejects a missing cookie, invalid metadata or failed bootstrap", async () => {
        const names = { header: "X-Custom-CSRF", cookie: "custom-token" };
        const fetchMock = vi
            .fn()
            .mockResolvedValueOnce(Response.json(names))
            .mockResolvedValueOnce(Response.json({ ...names, header: "" }))
            .mockResolvedValueOnce(new Response(null, { status: 503 }));
        vi.stubGlobal("fetch", fetchMock);
        await expect(bootstrapCsrf()).rejects.toThrow("Invalid session bootstrap");
        document.cookie = "custom-token=hello%20world; path=/";
        await expect(bootstrapCsrf()).rejects.toThrow("Invalid session bootstrap");
        await expect(bootstrapCsrf()).rejects.toThrow("Unable to initialize the session");
        expect(document.querySelector('meta[name="csrf-header"]')).toBeNull();
    });
});

describe("requestJson", () => {
    it("forwards the configured CSRF cookie on unsafe requests", async () => {
        document.head.insertAdjacentHTML(
            "beforeend",
            '<meta name="csrf-header" content="X-Custom-CSRF"><meta name="csrf-cookie" content="custom-token">',
        );
        document.cookie = "custom-token=hello%20world; path=/";
        const fetchMock = vi
            .fn<(input: RequestInfo | URL, init?: RequestInit) => Promise<Response>>()
            .mockResolvedValue(Response.json({ ok: true }));
        vi.stubGlobal("fetch", fetchMock);
        await requestJson(
            "/api/example",
            { method: "POST", body: JSON.stringify({ x: 1 }) },
            z.object({ ok: z.boolean() }),
        );
        const headers = new Headers(fetchMock.mock.calls[0]?.[1]?.headers);
        expect(headers.get("X-Custom-CSRF")).toBe("hello world");
        expect(headers.get("Content-Type")).toBe("application/json");
    });

    it("does not send a CSRF token on GET", async () => {
        document.cookie = "X-XSRF-TOKEN=secret; path=/";
        const fetchMock = vi
            .fn<(input: RequestInfo | URL, init?: RequestInit) => Promise<Response>>()
            .mockResolvedValue(Response.json({}));
        vi.stubGlobal("fetch", fetchMock);
        await requestJson("/api/example", undefined, z.object({}));
        expect(new Headers(fetchMock.mock.calls[0]?.[1]?.headers).has("X-XSRF-TOKEN")).toBe(false);
    });

    it("rejects malformed and missing decoded data", async () => {
        const fetchMock = vi
            .fn()
            .mockResolvedValueOnce(Response.json({ count: "invalid" }))
            .mockResolvedValueOnce(new Response(null, { status: 204 }));
        vi.stubGlobal("fetch", fetchMock);
        const contract = z.object({ count: z.number() });
        await expect(requestJson("/api/example", undefined, contract)).rejects.toThrow();
        await expect(requestJson("/api/example", undefined, contract)).rejects.toThrow();
    });

    it("returns undefined for a 204 response", async () => {
        vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response(null, { status: 204 })));
        await expect(
            requestJson("/api/example", { method: "DELETE" }, z.void()),
        ).resolves.toBeUndefined();
    });

    it("reports structured and non-JSON HTTP errors", async () => {
        vi.stubGlobal(
            "fetch",
            vi
                .fn()
                .mockResolvedValueOnce(
                    new Response(JSON.stringify({ errors: ["Denied", "Try again"] }), {
                        status: 403,
                    }),
                )
                .mockResolvedValueOnce(new Response("not json", { status: 502 })),
        );
        const error = await requestJson("/api/example", undefined, z.object({})).catch(
            (err: unknown) => err,
        );
        expect(error).toBeInstanceOf(ApiError);
        expect(error).toMatchObject({ status: 403, errors: ["Denied", "Try again"] });
        await expect(requestJson("/api/example", undefined, z.object({}))).rejects.toMatchObject({
            status: 502,
            errors: ["Request failed with status 502."],
        });
    });
});

import DOMPurify from "dompurify";

/**
 * Sanitize ticket message/thread HTML before rendering with v-html.
 * Strips scripts, iframes, event handlers, and unsafe URLs while preserving
 * basic formatting common in support emails and agent notes.
 */
export function sanitizeTicketHtml(rawHtml: string): string {
    return DOMPurify.sanitize(rawHtml, {
        ALLOWED_TAGS: [
            "a",
            "b",
            "blockquote",
            "br",
            "code",
            "div",
            "em",
            "h1",
            "h2",
            "h3",
            "h4",
            "hr",
            "i",
            "li",
            "ol",
            "p",
            "pre",
            "span",
            "strong",
            "table",
            "tbody",
            "td",
            "th",
            "thead",
            "tr",
            "u",
            "ul",
        ],
        ALLOWED_ATTR: ["href", "title", "target", "rel"],
        FORBID_TAGS: ["script", "style", "iframe", "object", "embed", "form", "input"],
        FORBID_ATTR: ["onerror", "onload", "onclick", "onmouseover"],
    });
}

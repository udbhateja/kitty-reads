// Turns Document AI's Markdown into plain text: the app shows it as it is, and the voice
// reads it, so marks like "#", "**" and "|" would only get in the way.

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", "#39": "'" };

export function plainText(markdown: string): string {
  return markdown
    .replace(/\r\n?/g, "\n")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|tr|li|h\d)>/gi, "\n")
    .replace(/<\/t[dh]>/gi, " ")
    .replace(/<[^>\n]+>/g, "") // other HTML tags
    .replace(/!\[[^\]]*\]\([^)]*\)/g, "") // pictures
    .replace(/\[([^\]]*)\]\([^)]*\)/g, "$1") // links keep their words
    .replace(/^```.*$/gm, "") // code fences
    .replace(/^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$/gm, "") // table rules
    .replace(/^\s*(#{1,6}|>)\s*/gm, "") // headings and quotes
    .replace(/^(\s*)[*+]\s+/gm, "$1• ") // list marks
    .replace(/\*\*|__|~~/g, "")
    .replace(/(^|[^\w*])[*_](\S(?:[^*_\n]*\S)?)[*_](?=[^\w*]|$)/gm, "$1$2") // *slanted* words
    .replace(/\|/g, " ")
    .replace(/&(amp|lt|gt|quot|apos|nbsp|#39);/g, (_, name) => ENTITIES[name])
    .replace(/[ \t]+/g, " ")
    .replace(/ *\n */g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

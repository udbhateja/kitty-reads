// Reads the Markdown file out of Document AI's ZIP. The ZIP holds "<name>/<name>.md",
// "<name>/metadata/page_001.json" and "manifest.json". Small enough to read by hand,
// like m4a.ts, so the function needs nothing from outside.

/** The biggest Markdown file we unpack. One page is a few KB. */
const MAX_MARKDOWN_BYTES = 1_000_000;

/** The text of the first .md file in the ZIP, or null when there is none or it can't be read. */
export async function readMarkdown(zip: Uint8Array<ArrayBuffer>): Promise<string | null> {
  const view = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
  const end = endOfDirectory(view);
  if (end === null) return null;

  let at = view.getUint32(end + 16, true);
  const count = view.getUint16(end + 10, true);
  for (let i = 0; i < count; i++) {
    if (at + 46 > zip.length || view.getUint32(at, true) !== 0x02014b50) return null;
    const method = view.getUint16(at + 10, true);
    const packedSize = view.getUint32(at + 20, true);
    const size = view.getUint32(at + 24, true);
    const nameLength = view.getUint16(at + 28, true);
    const skip = nameLength + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
    const local = view.getUint32(at + 42, true);
    const name = new TextDecoder().decode(zip.subarray(at + 46, at + 46 + nameLength));
    at += 46 + skip;

    if (!name.toLowerCase().endsWith(".md") || size > MAX_MARKDOWN_BYTES) continue;
    if (local + 30 > zip.length || view.getUint32(local, true) !== 0x04034b50) return null;
    const start = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
    const packed = zip.subarray(start, start + packedSize);
    if (packed.length !== packedSize) return null;
    try {
      if (method === 0) return new TextDecoder().decode(packed);
      if (method === 8) return await inflate(packed);
    } catch {
      return null;
    }
    return null;
  }
  return null;
}

/** Where the "end of central directory" record starts: in the last 64 KB + 22 bytes. */
function endOfDirectory(view: DataView): number | null {
  for (let at = view.byteLength - 22; at >= Math.max(0, view.byteLength - 65_557); at--) {
    if (view.getUint32(at, true) === 0x06054b50) return at;
  }
  return null;
}

async function inflate(packed: Uint8Array<ArrayBuffer>): Promise<string> {
  const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  if (bytes.length > MAX_MARKDOWN_BYTES) throw new Error("too big");
  return new TextDecoder().decode(bytes);
}

// Reads how long an M4A recording is, so a long one is turned away before Sarvam charges for it.
// An M4A file is a list of boxes. The "moov" box holds "mvhd", which has the length.

/** The length in seconds, or null when this is not an M4A file we can read. */
export function m4aSeconds(bytes: Uint8Array): number | null {
  if (bytes.length < 12 || name(bytes, 4) !== "ftyp") return null;
  const moov = findBox(bytes, 0, bytes.length, "moov");
  if (!moov) return null;
  const mvhd = findBox(bytes, moov.start, moov.end, "mvhd");
  if (!mvhd) return null;

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const at = mvhd.start; // the box's own data: version (1 byte), flags (3 bytes), then the times
  const version = bytes[at];
  let timescale: number;
  let duration: number;
  if (version === 1 && at + 32 <= mvhd.end) {
    timescale = view.getUint32(at + 20);
    duration = Number(view.getBigUint64(at + 24));
  } else if (version === 0 && at + 20 <= mvhd.end) {
    timescale = view.getUint32(at + 12);
    duration = view.getUint32(at + 16);
  } else {
    return null;
  }
  if (!timescale) return null;
  return duration / timescale;
}

/** Finds a box among the boxes from `from` to `to`. Returns where its data starts and ends. */
function findBox(bytes: Uint8Array, from: number, to: number, wanted: string): { start: number; end: number } | null {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = from;
  while (offset + 8 <= to) {
    let size = view.getUint32(offset);
    let header = 8;
    if (size === 1) {
      if (offset + 16 > to) return null;
      size = Number(view.getBigUint64(offset + 8));
      header = 16;
    } else if (size === 0) {
      size = to - offset; // the last box runs to the end
    }
    if (size < header || offset + size > to) return null;
    if (name(bytes, offset + 4) === wanted) return { start: offset + header, end: offset + size };
    offset += size;
  }
  return null;
}

function name(bytes: Uint8Array, at: number): string {
  return String.fromCharCode(...bytes.subarray(at, at + 4));
}

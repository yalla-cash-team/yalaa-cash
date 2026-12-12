/// Pixel size of a PNG, JPEG or WebP image, read from its header only. Null
/// when the header is truncated or not understood.
export interface ImageDimensions {
  width: number;
  height: number;
}

export function readImageDimensions(
  contentType: string,
  bytes: Uint8Array,
): ImageDimensions | null {
  const data = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const size =
    contentType === "image/png"
      ? pngSize(data)
      : contentType === "image/jpeg"
        ? jpegSize(data)
        : contentType === "image/webp"
          ? webpSize(data)
          : null;
  return size && size.width > 0 && size.height > 0 ? size : null;
}

function pngSize(data: Buffer): ImageDimensions | null {
  if (data.length < 24 || data.toString("latin1", 12, 16) !== "IHDR") {
    return null;
  }
  return { width: data.readUInt32BE(16), height: data.readUInt32BE(20) };
}

function jpegSize(data: Buffer): ImageDimensions | null {
  let offset = 2;
  while (offset + 4 <= data.length) {
    if (data[offset] !== 0xff) return null;
    const marker = data[offset + 1];
    if (marker === 0xff) {
      offset += 1; // fill byte
      continue;
    }
    const length = data.readUInt16BE(offset + 2);
    if (length < 2) return null;
    // Start-of-frame markers (C0-CF except the three that are not frames).
    if (
      marker >= 0xc0 &&
      marker <= 0xcf &&
      ![0xc4, 0xc8, 0xcc].includes(marker)
    ) {
      if (offset + 9 > data.length) return null;
      return {
        height: data.readUInt16BE(offset + 5),
        width: data.readUInt16BE(offset + 7),
      };
    }
    offset += 2 + length;
  }
  return null;
}

function webpSize(data: Buffer): ImageDimensions | null {
  if (data.length < 30) return null;
  switch (data.toString("latin1", 12, 16)) {
    case "VP8X":
      return {
        width: data.readUIntLE(24, 3) + 1,
        height: data.readUIntLE(27, 3) + 1,
      };
    case "VP8L": {
      if (data[20] !== 0x2f) return null;
      const bits = data.readUInt32LE(21);
      return {
        width: (bits & 0x3fff) + 1,
        height: ((bits >>> 14) & 0x3fff) + 1,
      };
    }
    case "VP8 ":
      if (data[23] !== 0x9d || data[24] !== 0x01 || data[25] !== 0x2a) {
        return null;
      }
      return {
        width: data.readUInt16LE(26) & 0x3fff,
        height: data.readUInt16LE(28) & 0x3fff,
      };
    default:
      return null;
  }
}

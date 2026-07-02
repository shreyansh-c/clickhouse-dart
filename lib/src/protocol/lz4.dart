// LZ4 block decompressor + compressor, plus ClickHouse compressed-frame read/write.
//
// ClickHouse compressed frame layout (25-byte header + compressed data):
//   [0:8]   CityHash128 high (BE uint64) — checksum of bytes [16:]
//   [8:16]  CityHash128 low  (BE uint64)
//   [16]    Method byte: 0x82 = LZ4
//   [17:21] Compressed size (LE uint32) = sizeof(compressed_data) + 9
//   [21:25] Uncompressed size (LE uint32)
//   [25:]   LZ4 block data

import 'dart:typed_data';

import 'city_hash.dart';

const int _methodLZ4 = 0x82;
const int _checksumSize = 16;
const int _compressHeaderSize = 9; // 1 + 4 + 4
const int _headerSize = 25; // 16 + 9

// ── Frame I/O ─────────────────────────────────────────────────────────────────

// writeLZ4Frame compresses [data] into a ClickHouse LZ4 frame and appends to [out].
void writeLZ4Frame(Uint8List data, List<int> out) {
  final compressed = lz4Compress(data);
  final compressedSize = compressed.length + _compressHeaderSize;
  final uncompressedSize = data.length;

  // Build the 9-byte sub-header + compressed data (the part that is checksummed)
  final frame = Uint8List(_compressHeaderSize + compressed.length);
  final bd = ByteData.sublistView(frame);
  frame[0] = _methodLZ4;
  bd.setUint32(1, compressedSize, Endian.little);
  bd.setUint32(5, uncompressedSize, Endian.little);
  frame.setRange(9, frame.length, compressed);

  // Compute CityHash128 over the 9-byte header + compressed data
  final hash = cityHash128(frame);

  // Write the 16-byte checksum: low 8 bytes LE, then high 8 bytes LE.
  final hashBytes = ByteData(16);
  hashBytes.setInt64(0, hash[0], Endian.little); // low word, little-endian
  hashBytes.setInt64(8, hash[1], Endian.little); // high word, little-endian
  out.addAll(hashBytes.buffer.asUint8List());

  // Write 9-byte header + compressed data
  out.addAll(frame);
}

// readLZ4Frame reads one ClickHouse LZ4 frame from [bytes] starting at [offset].
// Returns the decompressed data and the number of bytes consumed.
(Uint8List decompressed, int consumed) readLZ4Frame(Uint8List bytes, int offset) {
  if (bytes.length - offset < _headerSize) {
    throw Exception('lz4: not enough bytes for frame header');
  }

  final bd = ByteData.sublistView(bytes, offset);

  // Read the 16-byte checksum: low 8 bytes at [0:8], high 8 bytes at [8:16].
  final storedLow = bd.getInt64(0, Endian.little);
  final storedHigh = bd.getInt64(8, Endian.little);

  // Read sub-header
  final method = bytes[offset + 16];
  if (method != _methodLZ4) {
    throw Exception('lz4: unsupported compression method 0x${method.toRadixString(16)}');
  }
  final compressedSize = bd.getUint32(17, Endian.little); // includes 9-byte header
  final uncompressedSize = bd.getUint32(21, Endian.little);

  final compressedDataSize = compressedSize - _compressHeaderSize;
  if (compressedDataSize < 0 || bytes.length - offset - _headerSize < compressedDataSize) {
    throw Exception('lz4: frame data truncated');
  }

  // Verify checksum over bytes [offset+16 . offset+16+9+compressedDataSize]
  final frameData = bytes.sublist(offset + _checksumSize, offset + _headerSize + compressedDataSize);
  final hash = cityHash128(frameData);
  if (hash[0] != storedLow || hash[1] != storedHigh) {
    throw Exception('lz4: checksum mismatch — corrupted data');
  }

  // Decompress
  final compressedData = bytes.sublist(offset + _headerSize, offset + _headerSize + compressedDataSize);
  final decompressed = lz4Decompress(compressedData, uncompressedSize);
  final consumed = _headerSize + compressedDataSize;

  return (decompressed, consumed);
}

// ── LZ4 block decompressor ────────────────────────────────────────────────────

Uint8List lz4Decompress(Uint8List src, int expectedSize) {
  final dst = Uint8List(expectedSize);
  int si = 0; // source index
  int di = 0; // dest index

  while (si < src.length) {
    final token = src[si++];
    // Literal length
    int llLen = token >>> 4;
    if (llLen == 15) {
      int extra;
      do {
        extra = src[si++];
        llLen += extra;
      } while (extra == 255);
    }
    // Copy literals
    dst.setRange(di, di + llLen, src, si);
    si += llLen;
    di += llLen;

    // End of stream: no match if we've consumed all input
    if (si >= src.length) break;

    // Match offset (2 bytes LE)
    final offset = src[si] | (src[si + 1] << 8);
    si += 2;
    if (offset == 0) throw Exception('lz4: invalid offset 0');

    // Match length = (lower nibble + 4)
    int mlLen = (token & 0x0F) + 4;
    if ((token & 0x0F) == 15) {
      int extra;
      do {
        extra = src[si++];
        mlLen += extra;
      } while (extra == 255);
    }

    // Copy match (may overlap — must copy byte by byte)
    int matchPos = di - offset;
    for (int j = 0; j < mlLen; j++) {
      dst[di++] = dst[matchPos++];
    }
  }

  return dst;
}

// ── LZ4 block compressor ──────────────────────────────────────────────────────
//
// Simple hash-table approach. Produces valid LZ4 blocks (not streaming format).
// Hash table size = 2^16 = 65536 entries; each maps a 4-byte hash → input offset.

const int _hashBits = 16;
const int _hashSize = 1 << _hashBits;
const int _minMatch = 4;

Uint8List lz4Compress(Uint8List src) {
  final n = src.length;
  if (n == 0) return Uint8List(0);

  // Conservative output bound: n + n/255 + 16
  final out = <int>[];
  final hashTable = List<int>.filled(_hashSize, 0);

  int si = 0; // source read cursor
  int literalStart = 0; // start of pending literals

  void emitSequence(int matchOffset, int matchLen) {
    final litLen = si - literalStart;
    final src2 = src;

    // Token byte
    int tokenLL = litLen < 15 ? litLen : 15;
    int tokenML = matchLen < 19 ? matchLen - 4 : 15;
    out.add((tokenLL << 4) | tokenML);

    // Extra literal length
    if (litLen >= 15) {
      int rem = litLen - 15;
      while (rem >= 255) {
        out.add(255);
        rem -= 255;
      }
      out.add(rem);
    }

    // Literals
    out.addAll(src2.sublist(literalStart, literalStart + litLen));

    // Match offset (LE 16-bit)
    out.add(matchOffset & 0xFF);
    out.add((matchOffset >>> 8) & 0xFF);

    // Extra match length
    if (matchLen - 4 >= 15) {
      int rem = matchLen - 4 - 15;
      while (rem >= 255) {
        out.add(255);
        rem -= 255;
      }
      out.add(rem);
    }

    si += matchLen;
    literalStart = si;
  }

  // Ensure we don't compress within 5 bytes of the end (LZ4 spec: last 5 bytes must be literals)
  final limit = n - 5;

  while (si < limit) {
    if (si + _minMatch > n) break;

    // Hash 4 bytes at si
    final h = _hash4(src, si);
    final candidate = hashTable[h];
    hashTable[h] = si;

    // Check for a match
    if (candidate < si &&
        si - candidate < 65536 &&
        src[si] == src[candidate] &&
        src[si + 1] == src[candidate + 1] &&
        src[si + 2] == src[candidate + 2] &&
        src[si + 3] == src[candidate + 3]) {
      // Extend match
      int matchLen = _minMatch;
      while (si + matchLen < n - 5 &&
          src[si + matchLen] == src[candidate + matchLen]) {
        matchLen++;
      }
      final matchOffset = si - candidate;
      emitSequence(matchOffset, matchLen);
    } else {
      si++;
    }
  }

  // Flush remaining literals (last token has no match)
  final litLen = n - literalStart;
  int tokenLL = litLen < 15 ? litLen : 15;
  out.add(tokenLL << 4); // lower nibble = 0, no match
  if (litLen >= 15) {
    int rem = litLen - 15;
    while (rem >= 255) {
      out.add(255);
      rem -= 255;
    }
    out.add(rem);
  }
  out.addAll(src.sublist(literalStart));

  return Uint8List.fromList(out);
}

int _hash4(Uint8List src, int offset) {
  final v = (src[offset] & 0xFF) |
      ((src[offset + 1] & 0xFF) << 8) |
      ((src[offset + 2] & 0xFF) << 16) |
      ((src[offset + 3] & 0xFF) << 24);
  // Knuth multiplicative hash, then take top _hashBits
  return ((v * 0x9e3779b1) >>> (32 - _hashBits)) & (_hashSize - 1);
}

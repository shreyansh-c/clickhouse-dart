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
//
// When [highCompression] is set, the LZ4HC encoder is used — it produces
// byte-identical LZ4 block format (same 0x82 method byte, same decoder) but
// searches a hash chain for the *longest* match, yielding a better ratio.
// [level] scales the HC search depth (higher = slower, smaller output).
void writeLZ4Frame(Uint8List data, List<int> out,
    {bool highCompression = false, int level = 9}) {
  final compressed =
      highCompression ? lz4CompressHC(data, level: level) : lz4Compress(data);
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

// ── LZ4HC block compressor ────────────────────────────────────────────────────
//
// High-compression variant: instead of the single-slot hash table used by
// [lz4Compress] (which keeps only the most-recent position per hash and takes
// the first match found), LZ4HC maintains a hash *chain* — a linked list of all
// prior positions sharing a hash — and walks it to find the LONGEST match within
// the 64 KiB window. The emitted block is standard LZ4 (identical wire format
// and method byte), so any LZ4 decoder — including ClickHouse's — reads it back;
// only the compression ratio improves.
//
// [level] bounds how many chain candidates are examined per position
// (search depth = 1 << level), trading speed for ratio. Level 9 ≈ 512 probes.
const int _lz4hcWindow = 65535; // max representable match offset

Uint8List lz4CompressHC(Uint8List src, {int level = 9}) {
  final n = src.length;
  if (n == 0) return Uint8List(0);

  final out = <int>[];
  // head[hash] = most recent position with that hash; chain[pos] = previous
  // position sharing pos's hash (older, i.e. a strictly smaller index).
  final head = List<int>.filled(_hashSize, -1);
  final chain = List<int>.filled(n, -1);
  final maxAttempts = 1 << level.clamp(2, 16);

  int literalStart = 0;
  final limit = n - 5; // matches may not extend into the final 5 literal bytes

  void insert(int pos) {
    final h = _hash4(src, pos);
    chain[pos] = head[h];
    head[h] = pos;
  }

  void emit(int si, int matchOffset, int matchLen) {
    final litLen = si - literalStart;
    final tokenLL = litLen < 15 ? litLen : 15;
    final tokenML = matchLen < 19 ? matchLen - 4 : 15;
    out.add((tokenLL << 4) | tokenML);
    if (litLen >= 15) {
      var rem = litLen - 15;
      while (rem >= 255) {
        out.add(255);
        rem -= 255;
      }
      out.add(rem);
    }
    out.addAll(src.sublist(literalStart, si));
    out.add(matchOffset & 0xFF);
    out.add((matchOffset >>> 8) & 0xFF);
    if (matchLen - 4 >= 15) {
      var rem = matchLen - 4 - 15;
      while (rem >= 255) {
        out.add(255);
        rem -= 255;
      }
      out.add(rem);
    }
  }

  int si = 0;
  while (si < limit) {
    final h = _hash4(src, si);
    var cand = head[h];
    var bestLen = 0;
    var bestOffset = 0;
    var attempts = maxAttempts;
    while (cand >= 0 && attempts-- > 0) {
      final off = si - cand;
      // Chain positions strictly decrease, so `off` only grows — once it leaves
      // the window every remaining candidate is even farther. Stop.
      if (off > _lz4hcWindow) break;
      if (src[cand] == src[si] &&
          src[cand + 1] == src[si + 1] &&
          src[cand + 2] == src[si + 2] &&
          src[cand + 3] == src[si + 3]) {
        var len = _minMatch;
        while (si + len < limit && src[si + len] == src[cand + len]) {
          len++;
        }
        if (len > bestLen) {
          bestLen = len;
          bestOffset = off;
        }
      }
      cand = chain[cand];
    }
    insert(si);
    if (bestLen >= _minMatch) {
      emit(si, bestOffset, bestLen);
      // Insert the interior positions of the match so later searches can
      // reference substrings that start inside it.
      final end = si + bestLen;
      for (int k = si + 1; k < end && k < limit; k++) {
        insert(k);
      }
      si = end;
      literalStart = si;
    } else {
      si++;
    }
  }

  // Trailing literals (LZ4 requires the final run to close the block).
  final litLen = n - literalStart;
  final tokenLL = litLen < 15 ? litLen : 15;
  out.add(tokenLL << 4);
  if (litLen >= 15) {
    var rem = litLen - 15;
    while (rem >= 255) {
      out.add(255);
      rem -= 255;
    }
    out.add(rem);
  }
  out.addAll(src.sublist(literalStart));

  return Uint8List.fromList(out);
}

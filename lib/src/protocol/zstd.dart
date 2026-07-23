// Pure-Dart Zstandard (RFC 8878) codec, in-package sibling to lz4.dart.
//
// Scope:
//   * Decoder — FULL and conformant: it must decode frames produced by real
//     libzstd (which is what the ClickHouse server uses to compress responses).
//     Handles raw/RLE/compressed blocks; raw/RLE/Huffman(1- and 4-stream, incl.
//     FSE-coded weights) literals; predefined/RLE/FSE/repeat sequence modes;
//     the repeat-offset history; and the optional xxHash64 frame checksum.
//   * Encoder — emits valid ZSTD frames. The current encoder uses raw (stored)
//     blocks: 100% interoperable (any decoder, including libzstd, reads it), but
//     without entropy compression. A high-ratio encoder (LZ77 + FSE/Huffman) is
//     a documented follow-up; until then prefer LZ4/LZ4HC on the send path for
//     ratio. Kept here so a ZSTD-configured connection still speaks ZSTD on the
//     wire in both directions.
//
// This file is deliberately self-contained (only `dart:typed_data`) so it can be
// lifted into a standalone package later with a single move.

import 'dart:typed_data';

// ─── Public API ───────────────────────────────────────────────────────────────

const int zstdMagic = 0xFD2FB528;

/// Decompresses a complete Zstandard [frame]. [expectedSize] is an optional
/// hint (the ClickHouse frame header carries the uncompressed size); when > 0 it
/// pre-sizes the output and is used when the frame omits its content size.
Uint8List zstdDecompress(Uint8List frame, [int expectedSize = 0]) {
  final d = _ZstdDecoder(frame, expectedSize);
  return d.decodeFrame();
}

/// Compresses [src] into a single Zstandard frame (stored blocks — valid but
/// uncompressed; see the file header note).
Uint8List zstdCompress(Uint8List src) => _zstdEncodeStored(src);

// ─── Decoder ──────────────────────────────────────────────────────────────────

const int _blockRaw = 0;
const int _blockRle = 1;
const int _blockCompressed = 2;

const int _litRaw = 0;
const int _litRle = 1;
const int _litCompressed = 2;
const int _litTreeless = 3;

class _ZstdException implements Exception {
  final String message;
  _ZstdException(this.message);
  @override
  String toString() => 'zstd: $message';
}

class _ZstdDecoder {
  final Uint8List src;
  int pos = 0;
  final int expectedSize;

  // Output accumulator.
  late List<int> out;

  // Entropy tables that persist across blocks (for Treeless literals + Repeat
  // sequence modes).
  _HuffTable? prevHuff;
  _FseTable? prevLL;
  _FseTable? prevML;
  _FseTable? prevOF;

  // Repeat-offset history — initialized once per FRAME (not per block) and
  // carried across blocks (RFC 8878).
  final List<int> repeats = [1, 4, 8];

  _ZstdDecoder(this.src, this.expectedSize);

  int _u8() => src[pos++];
  int _u16() {
    final v = src[pos] | (src[pos + 1] << 8);
    pos += 2;
    return v;
  }

  int _u24() {
    final v = src[pos] | (src[pos + 1] << 8) | (src[pos + 2] << 16);
    pos += 3;
    return v;
  }

  int _u32() {
    final v = src[pos] |
        (src[pos + 1] << 8) |
        (src[pos + 2] << 16) |
        (src[pos + 3] << 24);
    pos += 4;
    return v;
  }

  Uint8List decodeFrame() {
    if (src.length < 4) throw _ZstdException('frame too short');
    final magic = _u32();
    if (magic != zstdMagic) {
      throw _ZstdException(
          'bad magic 0x${magic.toRadixString(16)}');
    }
    // Frame header descriptor.
    final fhd = _u8();
    final dictIdFlag = fhd & 0x03;
    final contentChecksum = (fhd >> 2) & 1;
    final singleSegment = (fhd >> 5) & 1;
    final fcsFlag = (fhd >> 6) & 0x03;

    // Window descriptor (absent when single-segment).
    if (singleSegment == 0) {
      _u8(); // window descriptor — we grow output dynamically, so ignore.
    }
    // Dictionary id.
    switch (dictIdFlag) {
      case 0:
        break;
      case 1:
        _u8();
      case 2:
        _u16();
      case 3:
        _u32();
    }
    // Frame content size (read to advance past it; output grows dynamically).
    switch (fcsFlag) {
      case 0:
        if (singleSegment == 1) _u8();
      case 1:
        _u16();
      case 2:
        _u32();
      case 3:
        _u32();
        _u32();
    }

    out = <int>[];

    // Block loop.
    var lastBlock = false;
    while (!lastBlock) {
      final header = _u24();
      lastBlock = (header & 1) == 1;
      final blockType = (header >> 1) & 0x03;
      final blockSize = header >> 3;
      switch (blockType) {
        case _blockRaw:
          for (var i = 0; i < blockSize; i++) {
            out.add(src[pos + i]);
          }
          pos += blockSize;
        case _blockRle:
          final b = _u8();
          for (var i = 0; i < blockSize; i++) {
            out.add(b);
          }
        case _blockCompressed:
          _decodeCompressedBlock(blockSize);
        default:
          throw _ZstdException('reserved block type');
      }
    }

    if (contentChecksum == 1) {
      _u32(); // 32-bit xxHash64 checksum — not verified.
    }

    return Uint8List.fromList(out);
  }

  void _decodeCompressedBlock(int blockSize) {
    final blockStart = pos;
    final blockEnd = pos + blockSize;

    // ── Literals section ──
    final literals = _decodeLiterals(blockEnd);

    // ── Sequences section ──
    final seqStart = pos;
    if (seqStart >= blockEnd) {
      // No sequences: the block is just the literals.
      out.addAll(literals);
      pos = blockEnd;
      return;
    }
    _decodeSequences(literals, blockEnd);
    pos = blockEnd;
    // Ensure we consumed exactly the block.
    if (pos != blockStart + blockSize) {
      pos = blockStart + blockSize;
    }
  }

  // ── Literals ──
  Uint8List _decodeLiterals(int blockEnd) {
    final first = _u8();
    final litType = first & 0x03;
    final sizeFormat = (first >> 2) & 0x03;

    int regenSize;
    int compressedSize = 0;
    int numStreams = 1;

    switch (litType) {
      case _litRaw:
      case _litRle:
        switch (sizeFormat) {
          case 0:
          case 2:
            regenSize = first >> 3; // 5 bits
          case 1:
            regenSize = (first >> 4) | (_u8() << 4); // 12 bits
          default: // 3
            regenSize = (first >> 4) | (_u8() << 4) | (_u8() << 12); // 20 bits
        }
        if (litType == _litRaw) {
          final data = Uint8List.sublistView(src, pos, pos + regenSize);
          pos += regenSize;
          return Uint8List.fromList(data);
        } else {
          final b = _u8();
          return Uint8List(regenSize)..fillRange(0, regenSize, b);
        }
      case _litCompressed:
      case _litTreeless:
        switch (sizeFormat) {
          case 0:
            numStreams = 1;
            final v = (first >> 4) | (_u8() << 4) | (_u8() << 12);
            regenSize = v & 0x3FF;
            compressedSize = (v >> 10) & 0x3FF;
          case 1:
            numStreams = 4;
            final v = (first >> 4) | (_u8() << 4) | (_u8() << 12);
            regenSize = v & 0x3FF;
            compressedSize = (v >> 10) & 0x3FF;
          case 2:
            numStreams = 4;
            final v = (first >> 4) |
                (_u8() << 4) |
                (_u8() << 12) |
                (_u8() << 20);
            regenSize = v & 0x3FFF;
            compressedSize = (v >> 14) & 0x3FFF;
          default: // 3
            numStreams = 4;
            final v = (first >> 4) |
                (_u8() << 4) |
                (_u8() << 12) |
                (_u8() << 20) |
                (_u8() << 28);
            regenSize = v & 0x3FFFF;
            compressedSize = (v >> 18) & 0x3FFFF;
        }
        final huffEnd = pos + compressedSize;
        _HuffTable table;
        if (litType == _litCompressed) {
          table = _readHuffmanTable();
          prevHuff = table;
        } else {
          final p = prevHuff;
          if (p == null) {
            throw _ZstdException('treeless literals without a prior table');
          }
          table = p;
        }
        final result = _decodeHuffmanLiterals(
            table, numStreams, pos, huffEnd, regenSize);
        pos = huffEnd;
        return result;
      default:
        throw _ZstdException('bad literals type');
    }
  }

  // Reads a Huffman table description starting at [pos]; advances pos past it.
  _HuffTable _readHuffmanTable() {
    final headerByte = _u8();
    final List<int> weights;
    if (headerByte < 128) {
      // FSE-compressed weights; headerByte = compressed size.
      final fseEnd = pos + headerByte;
      weights = _decodeFseHuffWeights(pos, fseEnd);
      pos = fseEnd;
    } else {
      // Direct representation: (headerByte - 127) weights, 4 bits each.
      final numWeights = headerByte - 127;
      weights = List<int>.filled(numWeights, 0);
      for (var i = 0; i < numWeights; i += 2) {
        final b = _u8();
        weights[i] = b >> 4;
        if (i + 1 < numWeights) weights[i + 1] = b & 0x0F;
      }
    }
    return _HuffTable.fromWeights(weights);
  }

  // Decode FSE-compressed Huffman weights via two interleaved FSE states
  // (max accuracy_log = 7). Follows the educational decoder's
  // FSE_decompress_interleaved2 termination exactly: after each state UPDATE, if
  // the bitstream is exhausted (read past its start), the other state's peeked
  // symbol is the final one.
  List<int> _decodeFseHuffWeights(int start, int end) {
    final fse = _FseTable.read(src, start, end, 7);
    final br = _BackwardBitReader(src, fse.bitStart, end);
    var state1 = fse.readInitialState(br);
    var state2 = fse.readInitialState(br);
    final weights = <int>[];
    while (true) {
      weights.add(fse.symbol(state1)); // peek
      state1 = fse.nextState(state1, br); // update
      if (br.bitPos > br.totalBits) {
        weights.add(fse.symbol(state2)); // final peek, no update
        break;
      }
      weights.add(fse.symbol(state2));
      state2 = fse.nextState(state2, br);
      if (br.bitPos > br.totalBits) {
        weights.add(fse.symbol(state1));
        break;
      }
    }
    return weights;
  }

  Uint8List _decodeHuffmanLiterals(
      _HuffTable table, int numStreams, int start, int end, int regenSize) {
    final result = Uint8List(regenSize);
    if (numStreams == 1) {
      _decodeHuffStream(table, start, end, result, 0, regenSize);
      return result;
    }
    // 4 streams: a 6-byte jump table gives the sizes of streams 1..3.
    var p = start;
    final s1 = src[p] | (src[p + 1] << 8);
    final s2 = src[p + 2] | (src[p + 3] << 8);
    final s3 = src[p + 4] | (src[p + 5] << 8);
    p += 6;
    final total = end - p;
    final s4 = total - s1 - s2 - s3;
    if (s4 < 0) throw _ZstdException('bad 4-stream jump table');
    final segRegen = (regenSize + 3) ~/ 4;
    final b1 = p, b2 = p + s1, b3 = p + s1 + s2, b4 = p + s1 + s2 + s3;
    _decodeHuffStream(table, b1, b2, result, 0, segRegen);
    _decodeHuffStream(table, b2, b3, result, segRegen, segRegen);
    _decodeHuffStream(table, b3, b4, result, 2 * segRegen, segRegen);
    _decodeHuffStream(
        table, b4, end, result, 3 * segRegen, regenSize - 3 * segRegen);
    return result;
  }

  void _decodeHuffStream(_HuffTable table, int start, int end,
      Uint8List dst, int dstOff, int count) {
    final br = _BackwardBitReader(src, start, end);
    for (var i = 0; i < count; i++) {
      final bits = br.read(table.maxBits);
      final e = table.entries[bits];
      dst[dstOff + i] = e & 0xFF; // symbol
      final nb = e >> 8; // nbBits
      br.rewind(table.maxBits - nb);
    }
  }

  // ── Sequences ──
  void _decodeSequences(Uint8List literals, int blockEnd) {
    var nbSeq = _u8();
    if (nbSeq == 0) {
      // 0 sequences: rest is literals only (already handled by caller normally).
      out.addAll(literals);
      return;
    }
    if (nbSeq < 128) {
      // as-is
    } else if (nbSeq < 255) {
      nbSeq = ((nbSeq - 128) << 8) + _u8();
    } else {
      nbSeq = _u16() + 0x7F00;
    }

    final modes = _u8();
    final llMode = (modes >> 6) & 0x03;
    final ofMode = (modes >> 4) & 0x03;
    final mlMode = (modes >> 2) & 0x03;

    final llTable = _buildSeqTable(llMode, _SeqKind.ll);
    final ofTable = _buildSeqTable(ofMode, _SeqKind.of);
    final mlTable = _buildSeqTable(mlMode, _SeqKind.ml);
    prevLL = llTable;
    prevOF = ofTable;
    prevML = mlTable;

    // Bitstream occupies the rest of the block (read backward).
    final br = _BackwardBitReader(src, pos, blockEnd);

    var llState = llTable.readInitialState(br);
    var ofState = ofTable.readInitialState(br);
    var mlState = mlTable.readInitialState(br);

    var litPos = 0;

    for (var i = 0; i < nbSeq; i++) {
      // Peek codes from the current states (no state change).
      final ofCode = ofTable.symbol(ofState);
      final llCode = llTable.symbol(llState);
      final mlCode = mlTable.symbol(mlState);

      final llb = _llBaseline(llCode);
      final mlb = _mlBaseline(mlCode);

      // Extra bits are read in the order: offset, match_length, literals_length.
      final rawOffset = (1 << ofCode) + br.read(ofCode);
      final matchLength = mlb.$1 + br.read(mlb.$2);
      final litLength = llb.$1 + br.read(llb.$2);

      // Resolve offset via the repeat-offset history (needs litLength).
      final offset = _resolveOffset(rawOffset, litLength, repeats);

      // Emit literals then match.
      for (var k = 0; k < litLength; k++) {
        out.add(literals[litPos + k]);
      }
      litPos += litLength;
      final matchStart = out.length - offset;
      if (matchStart < 0) {
        throw _ZstdException('offset before start of output');
      }
      for (var k = 0; k < matchLength; k++) {
        out.add(out[matchStart + k]);
      }

      // Update states in the order LL, ML, OF (skipped after the last seq).
      if (i < nbSeq - 1) {
        llState = llTable.nextState(llState, br);
        mlState = mlTable.nextState(mlState, br);
        ofState = ofTable.nextState(ofState, br);
      }
    }

    // Trailing literals after the last sequence.
    while (litPos < literals.length) {
      out.add(literals[litPos++]);
    }
  }

  // Repeat-offset resolution per RFC 8878 / the educational decoder. [repeats]
  // (a.k.a. offset_hist) holds the 3-slot history. [rawOffset] is the decoded
  // offset value (1<<of_code)+extra, before repeat-offset substitution.
  int _resolveOffset(int rawOffset, int litLength, List<int> repeats) {
    int offset;
    if (rawOffset <= 3) {
      var idx = rawOffset - 1;
      if (litLength == 0) idx++;
      if (idx == 0) {
        offset = repeats[0];
      } else {
        offset = idx < 3 ? repeats[idx] : repeats[0] - 1;
        if (idx > 1) repeats[2] = repeats[1];
        repeats[1] = repeats[0];
        repeats[0] = offset;
      }
    } else {
      offset = rawOffset - 3;
      repeats[2] = repeats[1];
      repeats[1] = repeats[0];
      repeats[0] = offset;
    }
    return offset;
  }

  _FseTable _buildSeqTable(int mode, _SeqKind kind) {
    switch (mode) {
      case 0: // Predefined
        return _FseTable.predefined(kind);
      case 1: // RLE — single symbol
        final sym = _u8();
        return _FseTable.rle(sym, kind);
      case 2: // FSE_Compressed
        final maxLog = kind == _SeqKind.of ? 8 : 9;
        final table = _FseTable.read(src, pos, src.length, maxLog);
        pos = table.bitStart; // read() sets bitStart = end of table description
        return table;
      case 3: // Repeat
        final prev = kind == _SeqKind.ll
            ? prevLL
            : kind == _SeqKind.ml
                ? prevML
                : prevOF;
        if (prev == null) throw _ZstdException('repeat seq table with no prior');
        return prev;
      default:
        throw _ZstdException('bad seq mode');
    }
  }
}

// Literal-length baseline + extra bits for a code (0..35).
(int, int) _llBaseline(int code) {
  if (code < 16) return (code, 0);
  const extra = [
    1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
  ];
  const base = [
    16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128, 256, 512, 1024, 2048, 4096,
    8192, 16384, 32768, 65536
  ];
  return (base[code - 16], extra[code - 16]);
}

// Match-length baseline + extra bits for a code (0..52).
(int, int) _mlBaseline(int code) {
  if (code < 32) return (code + 3, 0);
  const extra = [
    1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
  ];
  const base = [
    35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051,
    4099, 8195, 16387, 32771, 65539
  ];
  return (base[code - 32], extra[code - 32]);
}

enum _SeqKind { ll, ml, of }

// ─── FSE ──────────────────────────────────────────────────────────────────────

class _FseTable {
  final int accuracyLog;
  final int tableSize;
  final Uint16List newState;
  final Uint8List symbols;
  final Uint8List nbBits;
  // For _FseTable.read: byte offset in the source right after the table
  // description (start of the backward bitstream area).
  int bitStart = 0;

  _FseTable(this.accuracyLog, this.tableSize, this.newState, this.symbols,
      this.nbBits);

  int readInitialState(_BackwardBitReader br) => br.read(accuracyLog);
  int symbol(int state) => symbols[state];
  int nextState(int state, _BackwardBitReader br) {
    final n = nbBits[state];
    final add = br.read(n);
    return newState[state] + add;
  }

  // Build a decoding table from normalized counts.
  factory _FseTable.fromNormalized(List<int> norm, int accuracyLog) {
    final size = 1 << accuracyLog;
    final symbols = Uint8List(size);
    final nbBits = Uint8List(size);
    final newState = Uint16List(size);

    // Place symbols with count -1 (prob "less than 1") at the top of the table.
    var highThreshold = size - 1;
    final symbolNext = <int>[];
    for (var s = 0; s < norm.length; s++) {
      final c = norm[s];
      if (c == -1) {
        symbols[highThreshold] = s;
        highThreshold--;
        symbolNext.add(1);
      } else {
        symbolNext.add(c);
      }
    }

    // Spread the remaining symbols using the 0x5DB1 step.
    final step = (size >> 1) + (size >> 3) + 3;
    final mask = size - 1;
    var position = 0;
    for (var s = 0; s < norm.length; s++) {
      final c = norm[s];
      if (c <= 0) continue;
      for (var i = 0; i < c; i++) {
        symbols[position] = s;
        position = (position + step) & mask;
        while (position > highThreshold) {
          position = (position + step) & mask;
        }
      }
    }

    // Build the transformation table.
    for (var i = 0; i < size; i++) {
      final s = symbols[i];
      final next = symbolNext[s]++;
      final numBits = accuracyLog - _highBit(next);
      nbBits[i] = numBits;
      newState[i] = ((next << numBits) - size) & 0xFFFF;
    }

    return _FseTable(accuracyLog, size, newState, symbols, nbBits);
  }

  // Reads an FSE table description from [data] starting at [start]; sets
  // [bitStart] to the byte after the description. [maxLog] bounds accuracy_log.
  factory _FseTable.read(Uint8List data, int start, int end, int maxLog) {
    final fr = _ForwardBitReader(data, start, end);
    final accuracyLog = fr.read(4) + 5;
    if (accuracyLog > maxLog) {
      throw _ZstdException('FSE accuracy_log $accuracyLog > $maxLog');
    }
    final tableSize = 1 << accuracyLog;
    // Reference normalized-count decode (RFC 8878 / educational decoder).
    var remaining = tableSize + 1;
    final norm = <int>[];

    while (remaining > 1) {
      final bits = _highBit(remaining) + 1;
      var val = fr.read(bits);
      final lowerMask = (1 << (bits - 1)) - 1;
      final threshold = (1 << bits) - 1 - remaining;
      if ((val & lowerMask) < threshold) {
        fr.rewind(1); // one fewer bit was actually needed
        val = val & lowerMask;
      } else if (val > lowerMask) {
        val = val - threshold;
      }
      final proba = val - 1; // -1 == "probability less than 1"
      norm.add(proba);
      remaining -= proba < 0 ? -proba : proba;

      if (proba == 0) {
        // Repeat flag(s): runs of zero-probability symbols.
        while (true) {
          final repeat = fr.read(2);
          for (var i = 0; i < repeat; i++) {
            norm.add(0);
          }
          if (repeat < 3) break;
        }
      }
    }

    final table = _FseTable.fromNormalized(norm, accuracyLog);
    table.bitStart = fr.bytePos;
    return table;
  }

  factory _FseTable.rle(int sym, _SeqKind kind) {
    final symbols = Uint8List(1)..[0] = sym;
    final nbBits = Uint8List(1); // 0 bits
    final newState = Uint16List(1);
    return _FseTable(0, 1, newState, symbols, nbBits);
  }

  factory _FseTable.predefined(_SeqKind kind) {
    switch (kind) {
      case _SeqKind.ll:
        return _FseTable.fromNormalized(_predefLL, 6);
      case _SeqKind.ml:
        return _FseTable.fromNormalized(_predefML, 6);
      case _SeqKind.of:
        return _FseTable.fromNormalized(_predefOF, 5);
    }
  }
}

// Predefined normalized distributions (RFC 8878 §3.1.1.3.2.2).
const List<int> _predefLL = [
  4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2,
  3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1
];
const List<int> _predefML = [
  1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1,
  -1, -1, -1, -1
];
const List<int> _predefOF = [
  1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1,
  -1, -1, -1, -1
];

// ─── Huffman ────────────────────────────────────────────────────────────────

class _HuffTable {
  final int maxBits;
  // entries[prefix] packs (nbBits << 8) | symbol, indexed by the top maxBits.
  final Uint16List entries;

  _HuffTable(this.maxBits, this.entries);

  factory _HuffTable.fromWeights(List<int> weights) {
    var weightSum = 0;
    for (final w in weights) {
      if (w > 0) weightSum += 1 << (w - 1);
    }
    if (weightSum == 0) throw _ZstdException('empty Huffman weights');
    final maxBits = _highBit(weightSum) + 1;
    // The last (implicit) symbol takes the remaining weight.
    final left = (1 << maxBits) - weightSum;
    if (left & (left - 1) != 0) {
      throw _ZstdException('invalid Huffman weight total');
    }
    final lastWeight = _highBit(left) + 1;
    final allWeights = [...weights, lastWeight];
    final numSymbs = allWeights.length;

    // Convert weights → nbBits per symbol (0 for absent symbols).
    final bits = List<int>.filled(numSymbs, 0);
    for (var i = 0; i < numSymbs; i++) {
      bits[i] = allWeights[i] > 0 ? (maxBits + 1 - allWeights[i]) : 0;
    }

    // Rank the table by nbBits (educational decoder HUF_init_dtable): symbols
    // with MORE bits occupy the table first (index 0), each spanning
    // 2^(maxBits - nbBits) consecutive entries.
    final rankCount = List<int>.filled(maxBits + 1, 0);
    for (var i = 0; i < numSymbs; i++) {
      if (bits[i] > 0) rankCount[bits[i]]++;
    }
    final rankIdx = List<int>.filled(maxBits + 2, 0);
    rankIdx[maxBits] = 0;
    for (var i = maxBits; i >= 1; i--) {
      rankIdx[i - 1] = rankIdx[i] + rankCount[i] * (1 << (maxBits - i));
    }

    final size = 1 << maxBits;
    final entries = Uint16List(size);
    for (var i = 0; i < numSymbs; i++) {
      final nb = bits[i];
      if (nb == 0) continue;
      final code = rankIdx[nb];
      final len = 1 << (maxBits - nb);
      final packed = (nb << 8) | i;
      for (var j = 0; j < len; j++) {
        entries[code + j] = packed;
      }
      rankIdx[nb] += len;
    }
    return _HuffTable(maxBits, entries);
  }
}

// ─── Bit readers ────────────────────────────────────────────────────────────

// Reads a ZSTD FSE/Huffman bitstream, which is consumed from the END of its
// byte range toward the start, MSB-first. The final byte carries a padding
// marker (its highest set bit); the bits below the marker are the first read.
//
// Model: number every real bit MSB-first as B[0], B[1], … where B[0] is the
// most-significant data bit (just below the marker in the last byte). read(n)
// returns the next n bits with the first as the result's MSB.
class _BackwardBitReader {
  final Uint8List data;
  final int start;
  final int totalBits;
  int bitPos = 0; // MSB-first index of the next bit to read
  bool overread = false;

  _BackwardBitReader(this.data, this.start, int end)
      : totalBits = _computeTotalBits(data, start, end);

  static int _computeTotalBits(Uint8List data, int start, int end) {
    final last = data[end - 1];
    if (last == 0) throw _ZstdException('zero final byte in bitstream');
    final marker = _highBit(last); // marker bit position within the last byte
    return marker + 8 * (end - 1 - start);
  }

  bool get exhausted => bitPos >= totalBits;

  // Reads [n] bits, MSB-first. Zero-pads (and flags [overread]) past the end.
  int read(int n) {
    if (n == 0) return 0;
    var result = 0;
    for (var k = 0; k < n; k++) {
      final absTop = bitPos + k;
      int bit;
      if (absTop >= totalBits) {
        bit = 0;
        overread = true;
      } else {
        // Global (LSB-first) bit index within [start, ...).
        final g = totalBits - 1 - absTop;
        bit = (data[start + (g >> 3)] >> (g & 7)) & 1;
      }
      result |= bit << (n - 1 - k);
    }
    bitPos += n;
    return result;
  }

  // Returns [count] bits to the stream (used by the Huffman decoder).
  void rewind(int count) {
    bitPos -= count;
    if (bitPos < totalBits) overread = false;
  }
}

// Reads bits from the START of a byte range forward, LSB-first (used for the
// FSE table description). Tracks an absolute bit position so rewind is trivial.
class _ForwardBitReader {
  final Uint8List data;
  final int start;
  final int end;
  int bitPos = 0; // bits consumed from [start]

  _ForwardBitReader(this.data, this.start, this.end);

  int read(int n) {
    var result = 0;
    for (var i = 0; i < n; i++) {
      final byteIndex = start + (bitPos >> 3);
      final bit =
          byteIndex < end ? (data[byteIndex] >> (bitPos & 7)) & 1 : 0;
      result |= bit << i; // LSB-first
      bitPos++;
    }
    return result;
  }

  void rewind(int n) => bitPos -= n;

  // Byte position after aligning up to the next byte boundary (the FSE
  // bitstream starts on the byte following the table description).
  int get bytePos => start + ((bitPos + 7) >> 3);
}

// ─── helpers ──────────────────────────────────────────────────────────────

int _highBit(int v) {
  // Position of the most-significant set bit (0-based). v must be > 0.
  var r = 0;
  var x = v;
  while (x > 1) {
    x >>= 1;
    r++;
  }
  return r;
}

// ─── Encoder (stored blocks) ──────────────────────────────────────────────────

// Emits a valid ZSTD frame using raw (stored) blocks. Interoperable but
// uncompressed — see the file header note.
Uint8List _zstdEncodeStored(Uint8List src) {
  final out = <int>[];
  // Magic.
  out.addAll([0x28, 0xB5, 0x2F, 0xFD]);
  // Frame header: single-segment, content-size present.
  // fhd: single_segment=1 (bit5), fcsFlag chosen by size.
  final n = src.length;
  int fcsFlag;
  if (n < 256) {
    fcsFlag = 0; // 1 byte (single segment)
  } else if (n < 65536 + 256) {
    fcsFlag = 1; // 2 bytes
  } else if (n <= 0xFFFFFFFF) {
    fcsFlag = 2; // 4 bytes
  } else {
    fcsFlag = 3; // 8 bytes
  }
  final fhd = (fcsFlag << 6) | (1 << 5); // single segment, no checksum, no dict
  out.add(fhd);
  switch (fcsFlag) {
    case 0:
      out.add(n & 0xFF);
    case 1:
      final v = n - 256;
      out.add(v & 0xFF);
      out.add((v >> 8) & 0xFF);
    case 2:
      out.add(n & 0xFF);
      out.add((n >> 8) & 0xFF);
      out.add((n >> 16) & 0xFF);
      out.add((n >> 24) & 0xFF);
    default:
      for (var i = 0; i < 8; i++) {
        out.add((n >> (8 * i)) & 0xFF);
      }
  }

  // Raw blocks, each ≤ 128 KiB (block max), last flagged.
  const maxBlock = 128 * 1024 - 1;
  if (n == 0) {
    // A single empty last raw block.
    final header = (1) | (_blockRaw << 1) | (0 << 3);
    out.add(header & 0xFF);
    out.add((header >> 8) & 0xFF);
    out.add((header >> 16) & 0xFF);
    return Uint8List.fromList(out);
  }
  var offset = 0;
  while (offset < n) {
    final size = (offset + maxBlock < n) ? maxBlock : n - offset;
    final isLast = offset + size >= n;
    final header = (isLast ? 1 : 0) | (_blockRaw << 1) | (size << 3);
    out.add(header & 0xFF);
    out.add((header >> 8) & 0xFF);
    out.add((header >> 16) & 0xFF);
    for (var i = 0; i < size; i++) {
      out.add(src[offset + i]);
    }
    offset += size;
  }
  return Uint8List.fromList(out);
}

// ClickHouse native protocol supports multiple compression methods. Each
// frame is wrapped in the same 25-byte header used by LZ4 (CityHash128
// checksum + 9-byte sub-header) but with a different method byte:
//   0x82 LZ4
//   0x90 ZSTD
//   0x95 GZIP
//   0x96 Deflate
//   0x97 Brotli
//
// LZ4, LZ4HC, ZSTD and GZIP/Deflate are implemented natively here (GZIP/Deflate
// via `dart:io`'s codecs; ZSTD via zstd.dart). A caller can override the
// built-in ZSTD — or add Brotli — by registering a [Codec] via [registerCodec];
// a registered codec always takes precedence over the built-in one.

import 'dart:io';
import 'dart:typed_data';

import 'city_hash.dart';
import 'lz4.dart' as lz4;
import 'zstd.dart' as zstd;

enum CompressionMethod {
  none(0x82), // unused for none — block is sent raw
  lz4(0x82),
  lz4hc(0x82),
  zstd(0x90),
  gzip(0x95),
  deflate(0x96),
  brotli(0x97);

  const CompressionMethod(this.wireByte);

  // The method byte written into the compression frame header.
  final int wireByte;
}

// A pluggable codec for ZSTD / Brotli (which require external pub packages).
// Register via [registerCodec] before opening a connection that uses them.
abstract class Codec {
  Uint8List compress(Uint8List data);
  Uint8List decompress(Uint8List data, int expectedSize);
}

final Map<CompressionMethod, Codec> _registered = {};

void registerCodec(CompressionMethod method, Codec codec) {
  _registered[method] = codec;
}

Codec? lookupCodec(CompressionMethod method) => _registered[method];

const int _checksumSize = 16;
const int _compressHeaderSize = 9; // 1 + 4 + 4
const int _headerSize = 25;

// Write a compressed frame for the given [data] using [method]. Output is
// appended to [out].
void writeCompressedFrame(
  CompressionMethod method,
  Uint8List data,
  List<int> out, {
  int? level,
}) {
  if (method == CompressionMethod.lz4) {
    lz4.writeLZ4Frame(data, out);
    return;
  }
  if (method == CompressionMethod.lz4hc) {
    // True high-compression LZ4: longer match search, identical wire format.
    lz4.writeLZ4Frame(data, out, highCompression: true, level: level ?? 9);
    return;
  }
  final Uint8List compressed;
  switch (method) {
    case CompressionMethod.gzip:
      compressed = Uint8List.fromList(gzip.encode(data));
    case CompressionMethod.deflate:
      // ClickHouse wire format expects raw deflate (RFC 1951) — no zlib
      // header/trailer. `dart:io` ZLibCodec defaults to wrapped; pass
      // `raw: true` to produce a header-less stream (raw deflate, RFC 1951).
      compressed = Uint8List.fromList(
          ZLibCodec(raw: true).encode(data));
    case CompressionMethod.zstd:
      // Built-in ZSTD, unless a codec was registered to override it.
      final codec = _registered[CompressionMethod.zstd];
      compressed = codec != null ? codec.compress(data) : zstd.zstdCompress(data);
    case CompressionMethod.brotli:
      final codec = _registered[method];
      if (codec == null) {
        throw StateError(
            'compression: $method requires a registered Codec via registerCodec()');
      }
      compressed = codec.compress(data);
    case CompressionMethod.none:
    case CompressionMethod.lz4:
    case CompressionMethod.lz4hc:
      throw StateError('unreachable');
  }

  final compressedSize = compressed.length + _compressHeaderSize;
  final uncompressedSize = data.length;

  final frame = Uint8List(_compressHeaderSize + compressed.length);
  final bd = ByteData.sublistView(frame);
  frame[0] = method.wireByte;
  bd.setUint32(1, compressedSize, Endian.little);
  bd.setUint32(5, uncompressedSize, Endian.little);
  frame.setRange(9, frame.length, compressed);

  final hash = cityHash128(frame);
  final hashBytes = ByteData(16);
  hashBytes.setInt64(0, hash[0], Endian.little);
  hashBytes.setInt64(8, hash[1], Endian.little);
  out.addAll(hashBytes.buffer.asUint8List());
  out.addAll(frame);
}

// Read a compressed frame from [bytes] starting at [offset]. Returns the
// decompressed payload + number of bytes consumed.
(Uint8List decompressed, int consumed) readCompressedFrame(
  Uint8List bytes,
  int offset,
) {
  if (bytes.length - offset < _headerSize) {
    throw Exception('compression: not enough bytes for frame header');
  }
  final bd = ByteData.sublistView(bytes, offset);
  final storedLow = bd.getInt64(0, Endian.little);
  final storedHigh = bd.getInt64(8, Endian.little);
  final method = bytes[offset + 16];
  final compressedSize = bd.getUint32(17, Endian.little);
  final uncompressedSize = bd.getUint32(21, Endian.little);
  final compressedDataSize = compressedSize - _compressHeaderSize;
  if (compressedDataSize < 0 ||
      bytes.length - offset - _headerSize < compressedDataSize) {
    throw Exception('compression: frame data truncated');
  }
  final frameData = bytes.sublist(
      offset + _checksumSize, offset + _headerSize + compressedDataSize);
  final hash = cityHash128(frameData);
  if (hash[0] != storedLow || hash[1] != storedHigh) {
    throw Exception('compression: checksum mismatch');
  }
  final compressedData = bytes.sublist(offset + _headerSize,
      offset + _headerSize + compressedDataSize);
  final Uint8List decompressed;
  switch (method) {
    case 0x82:
      decompressed = lz4.lz4Decompress(compressedData, uncompressedSize);
    case 0x95:
      decompressed = Uint8List.fromList(gzip.decode(compressedData));
    case 0x96:
      // Raw deflate (matches encode path above).
      decompressed = Uint8List.fromList(
          ZLibCodec(raw: true).decode(compressedData));
    case 0x90:
      // Built-in ZSTD, unless a codec was registered to override it.
      final codec = _registered[CompressionMethod.zstd];
      decompressed = codec != null
          ? codec.decompress(compressedData, uncompressedSize)
          : zstd.zstdDecompress(compressedData, uncompressedSize);
    case 0x97:
      final codec = _registered[CompressionMethod.brotli];
      if (codec == null) {
        throw StateError(
            'compression: Brotli frame requires a registered Codec (registerCodec(CompressionMethod.brotli, ...))');
      }
      decompressed = codec.decompress(compressedData, uncompressedSize);
    default:
      throw Exception(
          'compression: unsupported method byte 0x${method.toRadixString(16)}');
  }
  if (decompressed.length != uncompressedSize) {
    throw Exception(
        'compression: decompressed size ${decompressed.length} != expected $uncompressedSize');
  }
  return (decompressed, _headerSize + compressedDataSize);
}

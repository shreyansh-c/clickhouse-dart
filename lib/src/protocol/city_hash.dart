// Port of github.com/go-faster/city CH128 (ClickHouse variant of CityHash128).
// Used to checksum ClickHouse LZ4 compression frames.
//
// All arithmetic is 64-bit unsigned wrapping. Dart `int` is signed-64 which
// wraps identically on overflow — only right-shifts differ: use `>>>` (logical,
// unsigned) rather than `>>` for uint64 shifts.

// ignore_for_file: constant_identifier_names
import 'dart:typed_data';

// Constants (stored as negative Dart ints = signed two's-complement of unsigned).
const int _k0 = -0x3c5a37a36834ced9; // 0xc3a5c85c97cb3127
const int _k1 = -0x4b6d499041670d8d; // 0xb492b66fbe98f273
const int _k2 = -0x651e95c4d06fbfb1; // 0x9ae16a3b2f90404f
const int _k3 = -0x36b62838af619aa9; // 0xc949d7c7509e6557
const int _mul128 = -0x622015f714c7d297; // 0x9ddfea08eb382d69

class _U128 {
  final int low;
  final int high;
  const _U128(this.low, this.high);
}

// Entry point: CH128(data) — returns (low, high) as a 2-element list.
List<int> cityHash128(Uint8List s) {
  final result = _ch128(s);
  return [result.low, result.high];
}

// ── low-level helpers ─────────────────────────────────────────────────────────

int _rot64(int val, int shift) {
  if (shift == 0) return val;
  return (val >>> shift) | (val << (64 - shift));
}

int _shiftMix(int val) => val ^ (val >>> 47);

int _fetch64(Uint8List s, int offset) {
  return ByteData.sublistView(s, offset, offset + 8).getUint64(0, Endian.little);
}

int _fetch32(Uint8List s, int offset) {
  return ByteData.sublistView(s, offset, offset + 4).getUint32(0, Endian.little);
}

// hash128to64 (Murmur-inspired)
int _hash128to64(_U128 x) {
  int a = (x.low ^ x.high) * _mul128;
  a ^= (a >>> 47);
  int b = (x.high ^ a) * _mul128;
  b ^= (b >>> 47);
  b *= _mul128;
  return b;
}

int _ch16(int u, int v) => _hash128to64(_U128(u, v));

// ch0to16 (ClickHouse variant, different from city.hash0to16)
int _ch0to16(Uint8List s, int offset, int length) {
  if (length > 8) {
    final a = _fetch64(s, offset);
    final b = _fetch64(s, offset + length - 8);
    return _ch16(a, _rot64(b + length, length)) ^ b;
  }
  if (length >= 4) {
    final a = _fetch32(s, offset);
    return _ch16(length + (a << 3), _fetch32(s, offset + length - 4));
  }
  if (length > 0) {
    final a = s[offset];
    final b = s[offset + (length >> 1)];
    final c = s[offset + length - 1];
    final y = (a & 0xFF) + ((b & 0xFF) << 8);
    final z = length + ((c & 0xFF) << 2);
    return _shiftMix(y * _k2 ^ z * _k3) * _k2;
  }
  return _k2;
}

// weakHash32Seeds
_U128 _weakHash32Seeds(int w, int x, int y, int z, int a, int b) {
  a += w;
  b = _rot64(b + a + z, 21);
  final c = a;
  a += x;
  a += y;
  b += _rot64(a, 44);
  return _U128(a + z, b + c);
}

_U128 _weakHash32SeedsByte(Uint8List s, int offset, int a, int b) {
  return _weakHash32Seeds(
    _fetch64(s, offset),
    _fetch64(s, offset + 8),
    _fetch64(s, offset + 16),
    _fetch64(s, offset + 24),
    a,
    b,
  );
}

// ── chMurmur — core of CH128Seed for len < 128 ───────────────────────────────

_U128 _chMurmur(Uint8List s, int sOffset, int sLen, _U128 seed) {
  int a = seed.low;
  int b = seed.high;
  int c = 0;
  int d = 0;
  int l = sLen - 16;
  if (l <= 0) {
    // length <= 16
    a = _shiftMix(a * _k1) * _k1;
    c = b * _k1 + _ch0to16(s, sOffset, sLen);
    d = _shiftMix(a + (sLen >= 8 ? _fetch64(s, sOffset) : c));
  } else {
    // length > 16
    c = _ch16(_fetch64(s, sOffset + sLen - 8) + _k1, a);
    d = _ch16(b + sLen, c + _fetch64(s, sOffset + sLen - 16));
    a += d;

    int cur = sOffset;
    int rem = l;
    while (true) {
      a ^= _shiftMix(_fetch64(s, cur) * _k1) * _k1;
      a *= _k1;
      b ^= a;
      c ^= _shiftMix(_fetch64(s, cur + 8) * _k1) * _k1;
      c *= _k1;
      d ^= c;
      cur += 16;
      rem -= 16;
      if (rem <= 0) break;
    }
  }
  a = _ch16(a, c);
  b = _ch16(d, b);
  return _U128(a ^ b, _ch16(b, a));
}

// ── CH128Seed — for len >= 128 ────────────────────────────────────────────────

_U128 _ch128Seed(Uint8List s, int sOffset, int sLen, _U128 seed) {
  if (sLen < 128) {
    return _chMurmur(s, sOffset, sLen, seed);
  }

  final tOffset = sOffset; // saved for tail hashing
  final tLen = sLen;

  _U128 v, w;
  int x = seed.low;
  int y = seed.high;
  int z = sLen * _k1;

  var vLow = _rot64(y ^ _k1, 49) * _k1 + _fetch64(s, sOffset);
  var vHigh = _rot64(vLow, 42) * _k1 + _fetch64(s, sOffset + 8);
  var wLow = _rot64(y + z, 35) * _k1 + x;
  var wHigh = _rot64(x + _fetch64(s, sOffset + 88), 53) * _k1;

  int cur = sOffset;
  int rem = sLen;

  while (rem >= 128) {
    // Roll 1
    x = _rot64(x + y + vLow + _fetch64(s, cur + 16), 37) * _k1;
    y = _rot64(y + vHigh + _fetch64(s, cur + 48), 42) * _k1;
    x ^= wHigh;
    y ^= vLow;
    z = _rot64(z ^ wLow, 33);
    v = _weakHash32SeedsByte(s, cur, vHigh * _k1, x + wLow);
    w = _weakHash32SeedsByte(s, cur + 32, z + wHigh, y);
    vLow = v.low; vHigh = v.high;
    wLow = w.low; wHigh = w.high;
    final tmp = z; z = x; x = tmp;
    cur += 64;
    rem -= 64;

    // Roll 2
    x = _rot64(x + y + vLow + _fetch64(s, cur + 16), 37) * _k1;
    y = _rot64(y + vHigh + _fetch64(s, cur + 48), 42) * _k1;
    x ^= wHigh;
    y ^= vLow;
    z = _rot64(z ^ wLow, 33);
    v = _weakHash32SeedsByte(s, cur, vHigh * _k1, x + wLow);
    w = _weakHash32SeedsByte(s, cur + 32, z + wHigh, y);
    vLow = v.low; vHigh = v.high;
    wLow = w.low; wHigh = w.high;
    final tmp2 = z; z = x; x = tmp2;
    cur += 64;
    rem -= 64;
  }

  y += _rot64(wLow, 37) * _k0 + z;
  x += _rot64(vLow + z, 49) * _k0;

  // Hash remaining chunks from the tail (0 < rem < 128 in multiples of 32)
  int i = 0;
  while (i < rem) {
    i += 32;
    y = _rot64(y - x, 42) * _k0 + vHigh;
    wLow += _fetch64(s, tOffset + tLen - i + 16);
    x = _rot64(x, 49) * _k0 + wLow;
    wLow += vLow;
    v = _weakHash32SeedsByte(s, tOffset + tLen - i, vLow, vHigh);
    vLow = v.low; vHigh = v.high;
  }

  x = _ch16(x, vLow);
  y = _ch16(y, wLow);

  return _U128(
    _ch16(x + vHigh, wHigh) + y,
    _ch16(x + wHigh, y + vHigh),
  );
}

// ── CH128 — public entry point ────────────────────────────────────────────────

_U128 _ch128(Uint8List s) {
  final n = s.length;
  if (n >= 16) {
    return _ch128Seed(
      s,
      16,
      n - 16,
      _U128(
        _fetch64(s, 0) ^ _k3,
        _fetch64(s, 8),
      ),
    );
  }
  if (n >= 8) {
    return _ch128Seed(
      s,
      0,
      0,
      _U128(
        _fetch64(s, 0) ^ (n * _k0),
        _fetch64(s, n - 8) ^ _k1,
      ),
    );
  }
  return _ch128Seed(s, 0, n, _U128(_k0, _k1));
}

import 'dart:math';
import 'dart:typed_data';

/// A self-signed certificate and its private key, PEM-encoded.
class SelfSignedCert {
  const SelfSignedCert({required this.certificatePem, required this.keyPem});

  final String certificatePem;
  final String keyPem;
}

/// Makes a self-signed server certificate for [ipAddresses] (IPv4), valid
/// from a day ago for [validity]. The host phone has no OpenSSL and Dart has
/// no X.509 support, so the certificate is encoded by hand: ECDSA P-256
/// (fast pure-Dart key generation; RSA prime hunting is far too slow).
SelfSignedCert generateSelfSignedCert({
  required List<String> ipAddresses,
  String commonName = 'Bridle',
  Duration validity = const Duration(days: 30),
}) {
  final random = Random.secure();
  final privateKey = _randomScalar(random);
  final publicKey = _P256.scalarMul(privateKey, _P256.generator);
  final uncompressed = _uncompressedPoint(publicKey);

  final skid = Uint8List.fromList(sha256(uncompressed).sublist(0, 20));
  final name = _name(commonName);
  final notBefore = DateTime.now().toUtc().subtract(const Duration(days: 1));
  final notAfter = notBefore.add(validity).add(const Duration(days: 1));
  final tbs = _derSequence([
    _der(0xa0, _derInteger(BigInt.from(2))), // version v3
    _derInteger(_randomSerial(random)),
    _signatureAlgorithm,
    name,
    _derSequence([_utcTime(notBefore), _utcTime(notAfter)]),
    name,
    _derSequence([
      _ecAlgorithm,
      _bitString(uncompressed),
    ]),
    _der(0xa3, _derSequence([
      _extension(
        _oid([2, 5, 29, 17]), // subjectAltName
        _derSequence([
          for (final ip in ipAddresses) _der(0x87, _ipv4Bytes(ip)),
        ]),
      ),
      _extension(
        _oid([2, 5, 29, 19]), // basicConstraints
        _derSequence([_der(0x01, const [0])]),
        critical: true,
      ),
      _extension(
        _oid([2, 5, 29, 15]), // keyUsage: digitalSignature + keyEncipherment
        _bitString(const [0xa0], unusedBits: 5),
        critical: true,
      ),
      _extension(
        _oid([2, 5, 29, 37]), // extendedKeyUsage: serverAuth
        _derSequence([_oid([1, 3, 6, 1, 5, 5, 7, 3, 1])]),
      ),
      _extension(_oid([2, 5, 29, 14]), _octetString(skid)), // subjectKeyId
      _extension(
        _oid([2, 5, 29, 35]), // authorityKeyId
        _derSequence([_der(0x80, skid)]),
      ),
    ])),
  ]);

  final signature = _P256.signSha256(tbs, privateKey, random);
  final certificate = _derSequence([
    tbs,
    _signatureAlgorithm,
    _bitString(signature),
  ]);

  final key = _derSequence([
    _derInteger(BigInt.zero),
    _ecAlgorithm,
    _octetString(_derSequence([
      _derInteger(BigInt.one),
      _octetString(_fixed32(privateKey)),
      _der(0xa0, _oid([1, 2, 840, 10045, 3, 1, 7])),
      _der(0xa1, _bitString(uncompressed)),
    ])),
  ]);

  return SelfSignedCert(
    certificatePem: _pem('CERTIFICATE', certificate),
    keyPem: _pem('PRIVATE KEY', key),
  );
}

final _signatureAlgorithm = _derSequence([_oid([1, 2, 840, 10045, 4, 3, 2])]);
final _ecAlgorithm = _derSequence([
  _oid([1, 2, 840, 10045, 2, 1]),
  _oid([1, 2, 840, 10045, 3, 1, 7]),
]);

Uint8List _uncompressedPoint(_Point point) {
  final out = Uint8List(65)..[0] = 4;
  out.setRange(1, 33, _fixed32(point.x));
  out.setRange(33, 65, _fixed32(point.y));
  return out;
}

BigInt _randomSerial(Random random) {
  var value = BigInt.zero;
  for (var i = 0; i < 16; i++) {
    value = (value << 8) | BigInt.from(random.nextInt(256));
  }
  // Keep the DER integer positive with no sign padding surprises.
  return value & BigInt.parse('7fffffffffffffffffffffffffffffff', radix: 16);
}

BigInt _randomScalar(Random random) {
  while (true) {
    var value = BigInt.zero;
    for (var i = 0; i < 32; i++) {
      value = (value << 8) | BigInt.from(random.nextInt(256));
    }
    if (value > BigInt.one && value < _P256.n) return value;
  }
}

Uint8List _fixed32(BigInt value) {
  final bytes = value.toRadixString(16);
  final padded = bytes.padLeft(64, '0');
  final out = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    out[i] = int.parse(padded.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

Uint8List _ipv4Bytes(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) {
    throw ArgumentError.value(ip, 'ip', 'Not an IPv4 address.');
  }
  return Uint8List.fromList([
    for (final part in parts) int.parse(part),
  ]);
}

String _pem(String label, Uint8List der) {
  const take = 64;
  final encoded = _base64(der);
  final lines = [
    for (var i = 0; i < encoded.length; i += take)
      encoded.substring(i, i + take > encoded.length ? encoded.length : i + take),
  ];
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}

String _base64(Uint8List bytes) {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final out = StringBuffer();
  for (var i = 0; i < bytes.length; i += 3) {
    final remaining = bytes.length - i;
    final b0 = bytes[i];
    final b1 = remaining > 1 ? bytes[i + 1] : 0;
    final b2 = remaining > 2 ? bytes[i + 2] : 0;
    out.write(alphabet[b0 >> 2]);
    out.write(alphabet[((b0 & 3) << 4) | (b1 >> 4)]);
    out.write(remaining > 1 ? alphabet[((b1 & 15) << 2) | (b2 >> 6)] : '=');
    out.write(remaining > 2 ? alphabet[b2 & 63] : '=');
  }
  return out.toString();
}

// --- DER encoding ---

Uint8List _der(int tag, List<int> content) {
  final out = BytesBuilder()
    ..addByte(tag)
    ..add(_derLength(content.length))
    ..add(content);
  return out.takeBytes();
}

Uint8List _derLength(int length) {
  if (length < 0x80) return Uint8List.fromList([length]);
  final bytes = <int>[];
  var value = length;
  while (value > 0) {
    bytes.insert(0, value & 0xff);
    value >>= 8;
  }
  return Uint8List.fromList([0x80 | bytes.length, ...bytes]);
}

Uint8List _derSequence(List<List<int>> parts) {
  final builder = BytesBuilder();
  for (final part in parts) {
    builder.add(part);
  }
  return _der(0x30, builder.takeBytes());
}

Uint8List _derInteger(BigInt value) {
  if (value == BigInt.zero) return _der(0x02, const [0]);
  final bytes = value.toRadixString(16);
  final padded = bytes.length.isOdd ? '0$bytes' : bytes;
  final content = <int>[
    for (var i = 0; i < padded.length; i += 2)
      int.parse(padded.substring(i, i + 2), radix: 16),
  ];
  if (content.first & 0x80 != 0) content.insert(0, 0);
  return _der(0x02, content);
}

Uint8List _oid(List<int> arcs) {
  final content = <int>[40 * arcs[0] + arcs[1]];
  for (final arc in arcs.sublist(2)) {
    var value = arc;
    final groups = [value & 0x7f];
    value >>= 7;
    while (value > 0) {
      groups.insert(0, 0x80 | (value & 0x7f));
      value >>= 7;
    }
    content.addAll(groups);
  }
  return _der(0x06, content);
}

Uint8List _octetString(List<int> content) => _der(0x04, content);

Uint8List _bitString(List<int> content, {int unusedBits = 0}) =>
    _der(0x03, [unusedBits, ...content]);

Uint8List _utf8String(String value) =>
    _der(0x0c, value.codeUnits);

Uint8List _utcTime(DateTime time) {
  String two(int v) => v.toString().padLeft(2, '0');
  final text = '${two(time.year % 100)}${two(time.month)}${two(time.day)}'
      '${two(time.hour)}${two(time.minute)}${two(time.second)}Z';
  return _der(0x17, text.codeUnits);
}

Uint8List _name(String commonName) => _derSequence([
      _der(0x31, _derSequence([_oid([2, 5, 4, 3]), _utf8String(commonName)])),
    ]);

Uint8List _extension(Uint8List oid, Uint8List value, {bool critical = false}) =>
    _derSequence([
      oid,
      if (critical) _der(0x01, const [0xff]),
      _octetString(value),
    ]);

// --- P-256 ECDSA ---

class _Point {
  const _Point(this.x, this.y);
  final BigInt x;
  final BigInt y;
}

class _P256 {
  static final BigInt p = _hex('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff');
  static final BigInt a = p - BigInt.from(3);
  static final BigInt n = _hex('ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551');
  static final _Point generator = _Point(
    _hex('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296'),
    _hex('4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5'),
  );

  static BigInt _hex(String value) => BigInt.parse(value, radix: 16);

  static BigInt _mod(BigInt value) {
    final result = value % p;
    return result < BigInt.zero ? result + p : result;
  }

  static _Point? _add(_Point? left, _Point? right) {
    if (left == null) return right;
    if (right == null) return left;
    final BigInt slope;
    if (left.x == right.x) {
      if (_mod(left.y + right.y) == BigInt.zero) return null;
      slope = _mod(
        (BigInt.from(3) * left.x * left.x + a) *
            (BigInt.from(2) * left.y).modInverse(p),
      );
    } else {
      slope = _mod((right.y - left.y) * (right.x - left.x).modInverse(p));
    }
    final x = _mod(slope * slope - left.x - right.x);
    final y = _mod(slope * (left.x - x) - left.y);
    return _Point(x, y);
  }

  static _Point scalarMul(BigInt scalar, _Point point) {
    _Point? result;
    var addend = point;
    var k = scalar;
    while (k > BigInt.zero) {
      if (k.isOdd) result = _add(result, addend);
      addend = _add(addend, addend)!;
      k >>= 1;
    }
    return result!;
  }

  /// DER-encoded ECDSA-SHA256 signature over [message].
  static Uint8List signSha256(
    List<int> message,
    BigInt privateKey,
    Random random,
  ) {
    final z = _bytesToBigInt(sha256(message));
    while (true) {
      final k = _randomScalar(random);
      final point = scalarMul(k, generator);
      final r = point.x % n;
      if (r == BigInt.zero) continue;
      final s = ((z + r * privateKey) * k.modInverse(n)) % n;
      if (s == BigInt.zero) continue;
      return _derSequence([_derInteger(r), _derInteger(s)]);
    }
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var value = BigInt.zero;
    for (final byte in bytes) {
      value = (value << 8) | BigInt.from(byte);
    }
    return value;
  }
}

// --- SHA-256 ---

/// SHA-256 digest of [data]. Dart's standard library has no hash functions.
Uint8List sha256(List<int> data) {
  const k = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  var h = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];

  final bitLength = data.length * 8;
  final padded = <int>[...data, 0x80];
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (var shift = 56; shift >= 0; shift -= 8) {
    padded.add((bitLength >> shift) & 0xff);
  }

  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

  final w = List<int>.filled(64, 0);
  for (var block = 0; block < padded.length; block += 64) {
    for (var i = 0; i < 16; i++) {
      final j = block + i * 4;
      w[i] = (padded[j] << 24) | (padded[j + 1] << 16) | (padded[j + 2] << 8) | padded[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var [a, b, c, d, e, f, g, hh] = h;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ (~e & g);
      final t1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h = [
      (h[0] + a) & 0xffffffff,
      (h[1] + b) & 0xffffffff,
      (h[2] + c) & 0xffffffff,
      (h[3] + d) & 0xffffffff,
      (h[4] + e) & 0xffffffff,
      (h[5] + f) & 0xffffffff,
      (h[6] + g) & 0xffffffff,
      (h[7] + hh) & 0xffffffff,
    ];
  }

  final out = Uint8List(32);
  for (var i = 0; i < 8; i++) {
    out[i * 4] = (h[i] >> 24) & 0xff;
    out[i * 4 + 1] = (h[i] >> 16) & 0xff;
    out[i * 4 + 2] = (h[i] >> 8) & 0xff;
    out[i * 4 + 3] = h[i] & 0xff;
  }
  return out;
}

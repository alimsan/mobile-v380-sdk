import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';

/// Fungsi kriptografi dan checksum untuk protokol Tange365 / iCam365.
class Icam365Crypto {
  static const List<int> _tgXorKey = <int>[
    0xF0,
    0xE1,
    0xD2,
    0xC3,
    0xB4,
    0xA5,
    0x96,
    0x87,
  ];

  static final Uint32List _crc32cTable = _buildCrcTable(0x82F63B78);
  static final Uint32List _crc32IeeeTable = _buildCrcTable(0xEDB88320);

  static Uint32List _buildCrcTable(int poly) {
    final table = Uint32List(256);
    for (int i = 0; i < 256; i++) {
      int c = i;
      for (int bit = 0; bit < 8; bit++) {
        c = (c & 1) != 0 ? ((c >>> 1) ^ poly) : (c >>> 1);
      }
      table[i] = c & 0xFFFFFFFF;
    }
    return table;
  }

  /// XOR simetris 8-byte untuk mendekode field `tgwebrtc2` & `v2/device/connection`.
  static Uint8List xorObfuscate(Uint8List data) {
    final out = Uint8List(data.length);
    for (int i = 0; i < data.length; i++) {
      out[i] = data[i] ^ _tgXorKey[i & 7];
    }
    return out;
  }

  /// Menambahkan padding `=` bila perlu lalu base64-decode dan XOR-decode ke UTF-8.
  static String decodeObfuscatedBase64(String rawBase64) {
    final clean = rawBase64.trim();
    if (clean.isEmpty) return '';
    final normalized = base64.normalize(clean);
    final bytes = base64Decode(normalized);
    return utf8.decode(xorObfuscate(bytes), allowMalformed: true);
  }

  static String encodeObfuscatedBase64(String plainText) {
    final raw = Uint8List.fromList(utf8.encode(plainText));
    return base64Encode(xorObfuscate(raw));
  }

  /// Enkripsi payload SCTP PPID=53 (AVAPI/media) dengan key16 dari server signaling.
  static Uint8List encryptSctpPayload(Uint8List plain, Uint8List key16) {
    if (key16.length < 16) {
      throw ArgumentError.value(key16.length, 'key16', 'Must be 16 bytes');
    }
    final shift = (plain.length % 29) & 0x0F;
    final out = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      out[i] = (plain[i] + key16[(shift + i) & 0x0F]) & 0xFF;
    }
    return out;
  }

  /// Dekripsi payload SCTP PPID=53 (AVAPI/media) dengan key16 dari server signaling.
  static Uint8List decryptSctpPayload(Uint8List cipher, Uint8List key16) {
    if (key16.length < 16) {
      throw ArgumentError.value(key16.length, 'key16', 'Must be 16 bytes');
    }
    final shift = (cipher.length % 29) & 0x0F;
    final out = Uint8List(cipher.length);
    for (int i = 0; i < cipher.length; i++) {
      out[i] = (cipher[i] - key16[(shift + i) & 0x0F]) & 0xFF;
    }
    return out;
  }

  /// CRC32c (Castagnoli) untuk header SCTP (disimpan Little-Endian pada byte 8..11).
  static int crc32c(Uint8List data) => _computeCrc(data, _crc32cTable);

  /// CRC32 IEEE 802.3 untuk atribut STUN FINGERPRINT (`0x8028`).
  static int crc32Ieee(Uint8List data) => _computeCrc(data, _crc32IeeeTable);

  static int _computeCrc(Uint8List data, Uint32List table) {
    int c = 0xFFFFFFFF;
    for (int i = 0; i < data.length; i++) {
      c = table[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// MD5 16-byte untuk long-term TURN key (`MD5("$user:$realm:$pass")`).
  static Uint8List md5Bytes(Uint8List data) {
    return MD5Digest().process(data);
  }

  /// HMAC-SHA1 20-byte untuk STUN/TURN `MESSAGE-INTEGRITY` (`0x0008`).
  static Uint8List hmacSha1(Uint8List key, Uint8List message) {
    final hmac = HMac(SHA1Digest(), 64)..init(KeyParameter(key));
    return hmac.process(message);
  }
}

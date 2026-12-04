import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cctv380_pro/protocol/v380_audio_codec.dart';
import 'package:cctv380_pro/protocol/v380_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

void _encryptEcb(Uint8List data, Uint8List key) {
  final engine = AESEngine()..init(true, KeyParameter(key));
  for (int i = 0; i + 16 <= data.length; i += 16) {
    engine.processBlock(data, i, data, i);
  }
}

void _decryptEcb(Uint8List data, Uint8List key) {
  final engine = AESEngine()..init(false, KeyParameter(key));
  for (int i = 0; i + 16 <= data.length; i += 16) {
    engine.processBlock(data, i, data, i);
  }
}

void main() {
  group('V380Crypto', () {
    test('generatePassword returns 64 bytes and decrypts back to password', () {
      const pw = 'rahasia123';
      final out = V380Crypto.generatePassword(pw, random: Random(42));
      expect(out.length, 64);

      final rk = Uint8List.sublistView(out, 0, 16);
      final enc = Uint8List.fromList(Uint8List.sublistView(out, 16, 64));
      final sk = Uint8List.fromList(ascii.encode('macrovideo+*#!^@'));

      // Verify rk is ASCII alphanumeric
      for (final b in rk) {
        final isAlphaNum =
            (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122);
        expect(isAlphaNum, isTrue);
      }

      // Reverse the two ECB passes: rk first, then sk
      _decryptEcb(enc, rk);
      _decryptEcb(enc, sk);

      final decoded = ascii.decode(enc).replaceAll('\x00', '');
      expect(decoded, pw);
    });

    test('generateMediaKey places little-endian ticket and magic constants', () {
      final key = V380Crypto.generateMediaKey(0x11223344);
      expect(
        key,
        equals(Uint8List.fromList([
          0x44, 0x33, 0x22, 0x11, // ticket LE
          0x5c, 0x79, 0x14, 0x2c, // 0x2c14795c LE
          0x46, 0x23, 0x81, 0x61, // 0x61812346 LE
          0xf0, 0x0d, 0x80, 0x82, // 0x82800df0 LE
        ])),
      );
    });

    test('decryptVideoFrame decrypts 64 bytes every 80-byte stride', () {
      final key = V380Crypto.generateMediaKey(123456);
      final plain = Uint8List.fromList(List.generate(160, (i) => i & 0xFF));
      final cipher = Uint8List.fromList(plain);

      final engine = AESEngine()..init(true, KeyParameter(key));
      for (int offset = 0; offset + 64 <= cipher.length; offset += 80) {
        for (int i = 0; i < 4; i++) {
          engine.processBlock(cipher, offset + i * 16, cipher, offset + i * 16);
        }
      }

      V380Crypto.decryptVideoFrame(cipher, key);
      expect(cipher, equals(plain));
    });

    test('decryptAudioFrame decrypts all aligned 16-byte blocks', () {
      final key = V380Crypto.generateMediaKey(777);
      final plain = Uint8List.fromList(List.generate(40, (i) => (i * 7) & 0xFF));
      final cipher = Uint8List.fromList(plain);

      _encryptEcb(cipher, key); // encrypts first 32 bytes, leaves last 8 untouched
      V380Crypto.decryptAudioFrame(cipher, key);
      expect(cipher, equals(plain));
    });

    test('V380AudioCodec decodes 256-byte IMA-ADPCM block to 505 A-law bytes', () {
      final silenceBlock = Uint8List(256);
      final alaw = V380AudioCodec.decodeImaAdpcmBlockToAlaw(silenceBlock);
      expect(alaw.length, 505);
      // 0 PCM encodes to 0xD5 in ITU-T G.711 A-law
      expect(alaw[0], 0xD5);
    });
  });
}

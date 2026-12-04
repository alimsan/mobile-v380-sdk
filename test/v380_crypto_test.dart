import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cctv380_pro/protocol/byte_utils.dart';
import 'package:cctv380_pro/protocol/v380_audio_codec.dart';
import 'package:cctv380_pro/protocol/v380_crypto.dart';
import 'package:cctv380_pro/protocol/v380_talk_client.dart';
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

    test('encryptAudioFrame round-trips with decryptAudioFrame', () {
      final key = V380Crypto.generateMediaKey(999);
      final original = Uint8List.fromList(
        List.generate(256, (i) => (i * 13) & 0xFF),
      );
      final buf = Uint8List.fromList(original);
      V380Crypto.encryptAudioFrame(buf, key);
      expect(buf, isNot(equals(original)));
      V380Crypto.decryptAudioFrame(buf, key);
      expect(buf, equals(original));
    });

    test('V380ImaAdpcmEncoder encodes 505 samples to 256 bytes and preserves stepIndex', () {
      final encoder = V380ImaAdpcmEncoder();
      final samples1 = Int16List.fromList(
        List.generate(
          V380ImaAdpcmEncoder.samplesPerBlock,
          (i) => ((sin(i * 0.25) * 12000)).round(),
        ),
      );
      final block1 = encoder.encodeBlock(samples1);
      expect(block1.length, 256);
      expect(block1[2], 0); // initial stepIndex starts at 0
      expect(encoder.stepIndex, greaterThan(0));

      final alaw1 = V380AudioCodec.decodeImaAdpcmBlockToAlaw(block1);
      expect(alaw1.length, 505);
      expect(alaw1[0], V380AudioCodec.linearToAlaw(samples1[0]));

      final expectedNextIdx = encoder.stepIndex;
      final samples2 = Int16List(V380ImaAdpcmEncoder.samplesPerBlock);
      final block2 = encoder.encodeBlock(samples2);
      expect(block2[2], expectedNextIdx);
    });

    test('V380TalkClient packet builders produce expected protocol bytes', () {
      final req = V380TalkClient.buildTalkRequestPacket(
        deviceId: 12345678,
        authTicket: 987654,
      );
      expect(req.length, 256);
      expect(readUint32LE(req, 0), 377);
      expect(readUint32LE(req, 4), 12345678);
      expect(readUint32LE(req, 8), 987654);
      expect(readUint32LE(req, 12), 1);

      final payload = Uint8List.fromList(List.filled(256, 0xAB));
      final frame = V380TalkClient.buildAudioFramePacket(payload, frameId: 259);
      expect(frame.length, 272);
      expect(readUint32LE(frame, 0), 180);
      expect(frame[4], 1);
      expect(frame[5], 0);
      expect(frame[6], 0x16);
      expect(readUint16LE(frame, 13), 256);
      expect(frame[15], 3); // 259 & 0xFF
      expect(frame.sublist(16), equals(payload));

      final ka = V380TalkClient.buildKeepAlivePacket();
      expect(ka.length, 16);
      expect(readUint32LE(ka, 0), 188);
    });
  });
}

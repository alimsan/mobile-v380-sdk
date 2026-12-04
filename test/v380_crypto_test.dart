import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cctv380_pro/protocol/byte_utils.dart';
import 'package:cctv380_pro/protocol/v380_audio_codec.dart';
import 'package:cctv380_pro/protocol/v380_client.dart';
import 'package:cctv380_pro/protocol/v380_cloud_dispatch.dart';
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

      final relayReq = V380TalkClient.buildRelayTalkRequestPacket(
        deviceId: 12345678,
        port: 8800,
        authTicket: 53018,
        sessionId: 1073090797,
        hdQuality: true,
      );
      expect(relayReq.length, 256);
      expect(readUint32LE(relayReq, 0), 377);
      expect(readUint32LE(relayReq, 4), 1002);
      expect(
        ascii.decode(relayReq.sublist(8, 26)),
        '12345678.nvdvr.net',
      );
      expect(readUint32LE(relayReq, 58), 8800);
      expect(readUint32LE(relayReq, 62), 12345678);
      expect(readUint32LE(relayReq, 66), 53018);
      expect(readUint32LE(relayReq, 70), 1073090797);
      expect(readUint32LE(relayReq, 74), 1);

      final relayFrame = V380TalkClient.buildAudioFramePacket(
        payload,
        frameId: 7,
        useCloudRelay: true,
      );
      expect(relayFrame.length, 272);
      expect(readUint32LE(relayFrame, 0), 1013);
      expect(relayFrame[6], 0x16);
      expect(relayFrame[15], 7);
    });

    test('V380CloudDispatch computeSign and parseRelayIps behave accurately', () {
      final sign = V380CloudDispatch.computeSign(
        deviceId: 12345678,
        platform: 10001,
        timestamp: 1700000000,
      );
      expect(sign.length, 40);
      expect(RegExp(r'^[0-9a-f]{40}$').hasMatch(sign), isTrue);
      expect(
        V380CloudDispatch.computeSign(
          deviceId: 12345678,
          platform: 10001,
          timestamp: 1700000000,
        ),
        sign,
      );

      final ips = V380CloudDispatch.parseRelayIps(
        '{"code":2000,"data":[{"ip":"1.2.3.4"},{"ip":"5.6.7.8"},{"ip":"1.2.3.4"},{"ip":""}]}',
      );
      expect(ips, equals(['1.2.3.4', '5.6.7.8']));
      expect(
        V380CloudDispatch.parseRelayIps('{"code":4001,"data":[{"ip":"1.2.3.4"}]}'),
        isEmpty,
      );
    });

    test('V380Client auth and stream login builders distinguish LAN vs Cloud Relay', () {
      final pw = Uint8List.fromList(List.generate(64, (i) => i & 0xFF));

      final lanAuth = V380Client.buildAuthPacket(
        deviceId: 12345678,
        port: 8800,
        username: 'admin',
        encryptedPassword: pw,
        useCloudRelay: false,
      );
      expect(lanAuth.length, 520);
      expect(readUint32LE(lanAuth, 0), 1167);
      expect(readUint32LE(lanAuth, 4), 120);
      expect(readUint32LE(lanAuth, 13), 12345678);
      expect(ascii.decode(lanAuth.sublist(49, 54)), 'admin');
      expect(lanAuth.sublist(81, 145), equals(pw));

      final relayAuth = V380Client.buildAuthPacket(
        deviceId: 12345678,
        port: 8800,
        username: 'admin',
        encryptedPassword: pw,
        useCloudRelay: true,
      );
      expect(relayAuth.length, 520);
      expect(readUint32LE(relayAuth, 0), 1167);
      expect(readUint32LE(relayAuth, 4), 1022);
      expect(readUint32LE(relayAuth, 13), 12345678);
      expect(ascii.decode(relayAuth.sublist(17, 35)), '12345678.nvdvr.net');
      expect(readUint32LE(relayAuth, 67), 8800);
      expect(ascii.decode(relayAuth.sublist(71, 76)), 'admin');
      expect(relayAuth.sublist(103, 167), equals(pw));

      final lanStream = V380Client.buildStreamLoginPacket(
        deviceId: 12345678,
        port: 8800,
        authTicket: 53018,
        sessionId: 999,
        streamQuality: 1,
        useCloudRelay: false,
      );
      expect(lanStream.length, 256);
      expect(readUint32LE(lanStream, 0), 301);
      expect(readUint32LE(lanStream, 4), 12345678);
      expect(readUint16LE(lanStream, 12), 20);
      expect(readUint32LE(lanStream, 14), 53018);
      expect(readUint32LE(lanStream, 22), 4097);
      expect(readUint32LE(lanStream, 26), 1);

      final relayStream = V380Client.buildStreamLoginPacket(
        deviceId: 12345678,
        port: 8800,
        authTicket: 53018,
        sessionId: 1073090797,
        streamQuality: 1,
        useCloudRelay: true,
      );
      expect(relayStream.length, 256);
      expect(readUint32LE(relayStream, 0), 301);
      expect(readUint32LE(relayStream, 4), 1022);
      expect(ascii.decode(relayStream.sublist(8, 26)), '12345678.nvdvr.net');
      expect(readUint32LE(relayStream, 58), 8800);
      expect(readUint32LE(relayStream, 62), 12345678);
      expect(readUint32LE(relayStream, 66), 53018);
      expect(readUint32LE(relayStream, 70), 1073090797);
      expect(readUint32LE(relayStream, 74), 1);
      expect(relayStream[78], 20);
      expect(readUint32LE(relayStream, 79), 1);
    });
  });
}

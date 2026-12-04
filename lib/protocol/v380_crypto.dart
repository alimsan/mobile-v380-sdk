import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';
import 'byte_utils.dart';

class V380Crypto {
  static final Uint8List _staticKey = Uint8List.fromList(
    ascii.encode('macrovideo+*#!^@'),
  );
  static const String _randomCharset =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  static Uint8List generatePassword(String password, {Random? random}) {
    final rng = random ?? Random.secure();
    final rk = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      rk[i] = _randomCharset.codeUnitAt(rng.nextInt(_randomCharset.length));
    }

    final pwBytes = ascii.encode(password);
    final pad = Uint8List(48);
    final copyLen = pwBytes.length < 48 ? pwBytes.length : 48;
    pad.setRange(0, copyLen, pwBytes);

    _transformEcbBlocks(pad, 48, _staticKey, forEncryption: true);
    _transformEcbBlocks(pad, 48, rk, forEncryption: true);

    final out = Uint8List(64);
    out.setRange(0, 16, rk);
    out.setRange(16, 64, pad);
    return out;
  }

  static Uint8List generateMediaKey(int authTicket) {
    final aesKey = Uint8List(16);
    writeUint32LE(aesKey, 0, authTicket);
    writeUint32LE(aesKey, 4, 0x2c14795c);
    writeUint32LE(aesKey, 8, 0x61812346);
    writeUint32LE(aesKey, 12, 0x82800df0);
    return aesKey;
  }

  static void decryptVideoFrame(Uint8List data, Uint8List aesKey) {
    final engine = AESEngine()..init(false, KeyParameter(aesKey));
    for (int offset = 0; offset + 64 <= data.length; offset += 80) {
      for (int i = 0; i < 4; i++) {
        final blockOffset = offset + i * 16;
        engine.processBlock(data, blockOffset, data, blockOffset);
      }
    }
  }

  static void decryptAudioFrame(Uint8List data, Uint8List aesKey) {
    final alignedSize = (data.length ~/ 16) * 16;
    if (alignedSize == 0) return;
    _transformEcbBlocks(data, alignedSize, aesKey, forEncryption: false);
  }

  static void encryptAudioFrame(Uint8List data, Uint8List aesKey) {
    final alignedSize = (data.length ~/ 16) * 16;
    if (alignedSize == 0) return;
    _transformEcbBlocks(data, alignedSize, aesKey, forEncryption: true);
  }

  static void decryptMediaPre2k(
    Uint8List data,
    Uint8List aesKey, {
    int mode = 1,
  }) {
    final int decryptLength;
    if (mode == 0 && data.length > 2048) {
      decryptLength = 2048;
    } else {
      decryptLength = (data.length ~/ 16) * 16;
    }
    if (decryptLength <= 0) return;
    _transformEcbBlocks(data, decryptLength, aesKey, forEncryption: false);
  }

  static void _transformEcbBlocks(
    Uint8List data,
    int length,
    Uint8List key, {
    required bool forEncryption,
  }) {
    final engine = AESEngine()..init(forEncryption, KeyParameter(key));
    for (int i = 0; i + 16 <= length; i += 16) {
      engine.processBlock(data, i, data, i);
    }
  }
}

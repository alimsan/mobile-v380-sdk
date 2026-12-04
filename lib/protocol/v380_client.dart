import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../models/frame_data.dart';
import 'byte_utils.dart';
import 'v380_audio_codec.dart';
import 'v380_commands.dart';
import 'v380_crypto.dart';
import 'v380_nal_parser.dart';

class AuthResult {
  final bool success;
  final bool isFatalAuthError;
  final String message;
  final int deviceVersion;
  final int authTicket;
  final int sessionId;

  const AuthResult({
    required this.success,
    this.isFatalAuthError = false,
    this.message = '',
    this.deviceVersion = 0,
    this.authTicket = 0,
    this.sessionId = 0,
  });
}

class StreamLoginResult {
  final bool success;
  final String message;
  final int communicationVersion;
  final int width;
  final int height;

  const StreamLoginResult({
    required this.success,
    this.message = '',
    this.communicationVersion = 0,
    this.width = 1280,
    this.height = 720,
  });
}

class V380Client {
  final String ip;
  final int port;
  final int deviceId;
  final String username;
  final String password;
  final int streamQuality; // 0 = SD, 1 = HD
  final bool useCloudRelay;

  Socket? _streamSocket;
  BufferedSocketReader? _streamReader;

  int authTicket = 0;
  int sessionId = 0;
  int deviceVersion = 0;
  int communicationVersion = 0;
  int frameWidth = 1280;
  int frameHeight = 720;
  int audioBits = 8;
  double _audioClockMs = 0;
  Uint8List _aesKey = Uint8List(16);
  VideoCodec _detectedCodec = VideoCodec.unknown;
  bool _stopped = false;

  V380Client({
    required this.ip,
    required this.port,
    required this.deviceId,
    required this.username,
    required this.password,
    required this.streamQuality,
    this.useCloudRelay = false,
  });

  bool get isStopped => _stopped;
  VideoCodec get detectedCodec => _detectedCodec;
  String get cloudHostname => '$deviceId.nvdvr.net';

  static Uint8List buildAuthPacket({
    required int deviceId,
    required int port,
    required String username,
    required Uint8List encryptedPassword,
    required bool useCloudRelay,
  }) {
    final cmd1167 = Uint8List(520);
    writeUint32LE(cmd1167, 0, 1167);
    writeUint32LE(cmd1167, 4, useCloudRelay ? 1022 : 120);
    cmd1167[8] = 31;
    writeUint32LE(cmd1167, 9, 1);
    writeUint32LE(cmd1167, 13, deviceId);

    final userBytes = ascii.encode(username);
    final pwCopyLen =
        encryptedPassword.length < 64 ? encryptedPassword.length : 64;

    if (useCloudRelay) {
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      final hostCopyLen = hostBytes.length < 50 ? hostBytes.length : 50;
      cmd1167.setRange(17, 17 + hostCopyLen, hostBytes);
      writeUint32LE(cmd1167, 67, port);
      final userCopyLen = userBytes.length < 32 ? userBytes.length : 32;
      cmd1167.setRange(71, 71 + userCopyLen, userBytes);
      cmd1167.setRange(103, 103 + pwCopyLen, encryptedPassword);
    } else {
      final userCopyLen = userBytes.length < 32 ? userBytes.length : 32;
      cmd1167.setRange(49, 49 + userCopyLen, userBytes);
      cmd1167.setRange(81, 81 + pwCopyLen, encryptedPassword);
    }
    return cmd1167;
  }

  static Uint8List buildStreamLoginPacket({
    required int deviceId,
    required int port,
    required int authTicket,
    required int sessionId,
    required int streamQuality,
    required bool useCloudRelay,
  }) {
    final cmd301 = Uint8List(256);
    writeUint32LE(cmd301, 0, 301);
    if (useCloudRelay) {
      writeUint32LE(cmd301, 4, 1022);
      final hostBytes = ascii.encode('$deviceId.nvdvr.net');
      final hostCopyLen = hostBytes.length < 50 ? hostBytes.length : 50;
      cmd301.setRange(8, 8 + hostCopyLen, hostBytes);
      writeUint32LE(cmd301, 58, port);
      writeUint32LE(cmd301, 62, deviceId);
      writeUint32LE(cmd301, 66, authTicket);
      writeUint32LE(cmd301, 70, sessionId);
      writeUint32LE(cmd301, 74, streamQuality); // 0=SD, 1=HD
      cmd301[78] = 20;
      writeUint32LE(cmd301, 79, 1);
    } else {
      writeUint32LE(cmd301, 4, deviceId);
      writeUint32LE(cmd301, 8, 0);
      writeUint16LE(cmd301, 12, 20);
      writeUint32LE(cmd301, 14, authTicket);
      writeUint32LE(cmd301, 22, 4097); // Audio ON
      writeUint32LE(cmd301, 26, streamQuality); // 0=SD, 1=HD
    }
    return cmd301;
  }

  Future<AuthResult> getAuthTicket({
    Duration connectTimeout = const Duration(seconds: 5),
  }) async {
    Socket? authSocket;
    BufferedSocketReader? reader;
    try {
      authSocket = await Socket.connect(
        ip,
        port,
        timeout: connectTimeout,
      );
      authSocket.setOption(SocketOption.tcpNoDelay, true);
      reader = BufferedSocketReader(authSocket);

      final encryptedPassword = V380Crypto.generatePassword(password);
      final cmd1167 = buildAuthPacket(
        deviceId: deviceId,
        port: port,
        username: username,
        encryptedPassword: encryptedPassword,
        useCloudRelay: useCloudRelay,
      );

      authSocket.add(cmd1167);
      await authSocket.flush();

      final resp = await reader.readExact(
        256,
        timeout: const Duration(seconds: 5),
      );
      if (resp == null || resp.length < 256) {
        return const AuthResult(
          success: false,
          message: 'Gagal menerima respon autentikasi dari kamera.',
        );
      }

      final respCmd = readUint32LE(resp, 0);
      if (respCmd != 1168) {
        return AuthResult(
          success: false,
          message: 'Respon autentikasi tidak dikenal (cmd=$respCmd).',
        );
      }

      final loginResult = readUint32LE(resp, 4);
      if (loginResult != 1001) {
        if (loginResult == 1002) {
          return const AuthResult(
            success: false,
            isFatalAuthError: false,
            message: 'Kamera tidak ditemukan di relay ini (kode 1002).',
          );
        }
        final msg = switch (loginResult) {
          1011 =>
            'Username tidak ditemukan di kamera (kode 1011). Cek username di V380 Pro (default: admin).',
          1012 => 'Password kamera salah atau belum diisi (kode 1012).',
          1018 => 'Device ID tidak cocok (kode 1018).',
          _ => 'Login ditolak kamera (kode $loginResult).',
        };
        return AuthResult(
          success: false,
          isFatalAuthError: true,
          message: msg,
        );
      }

      final version = resp[12];
      final ticket = readUint32LE(resp, 13);
      final session = readUint32LE(resp, 17);

      deviceVersion = version;
      authTicket = ticket;
      sessionId = session;

      return AuthResult(
        success: true,
        deviceVersion: version,
        authTicket: ticket,
        sessionId: session,
      );
    } on SocketException catch (e) {
      return AuthResult(
        success: false,
        message: 'Tidak dapat terhubung ke $ip:$port (${e.message}).',
      );
    } catch (e) {
      return AuthResult(
        success: false,
        message: 'Kesalahan autentikasi: $e',
      );
    } finally {
      await reader?.dispose();
      try {
        authSocket?.destroy();
      } catch (_) {}
    }
  }

  Future<StreamLoginResult> streamLogin() async {
    await closeStreamSocket();
    try {
      final sock = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 5),
      );
      sock.setOption(SocketOption.tcpNoDelay, true);
      _streamSocket = sock;
      _streamReader = BufferedSocketReader(sock);

      final cmd301 = buildStreamLoginPacket(
        deviceId: deviceId,
        port: port,
        authTicket: authTicket,
        sessionId: sessionId,
        streamQuality: streamQuality,
        useCloudRelay: useCloudRelay,
      );

      sock.add(cmd301);
      await sock.flush();

      Uint8List? resp401;
      if (useCloudRelay) {
        for (int attempt = 0; attempt < 5; attempt++) {
          final block = await _streamReader!.readExact(
            32,
            timeout: const Duration(seconds: 8),
          );
          if (block == null || block.length < 8) break;
          final cmd = readUint32LE(block, 0);
          if (cmd == 2000) continue; // Relay keep-alive before camera answers
          resp401 = block;
          break;
        }
      } else {
        resp401 = await _streamReader!.readAvailableAtLeast(
          25,
          maxBytes: 412,
          timeout: const Duration(seconds: 5),
        );
      }

      if (resp401 == null || resp401.length < 8) {
        return const StreamLoginResult(
          success: false,
          message: 'Gagal menerima respon stream login.',
        );
      }

      final respCmd = readUint32LE(resp401, 0);
      if (respCmd != 401) {
        return StreamLoginResult(
          success: false,
          message: 'Respon stream login tidak valid (cmd=$respCmd).',
        );
      }

      final result = readInt32LE(resp401, 4);
      if (result == -11 || result == -12) {
        return StreamLoginResult(
          success: false,
          message: 'Kamera menolak sesi stream (result=$result).',
        );
      }

      if (useCloudRelay) {
        communicationVersion = 0;
        frameWidth = 0;
        frameHeight = 0;
        audioBits = deviceVersion > 30 ? 16 : 8;
      } else {
        if (resp401.length >= 18) {
          communicationVersion = readUint16LE(resp401, 8);
          final w = readUint32LE(resp401, 10);
          final h = readUint32LE(resp401, 14);
          if (w > 0 && w <= 7680) frameWidth = w;
          if (h > 0 && h <= 4320) frameHeight = h;
        }
        if (resp401.length >= 25) {
          audioBits = resp401[23];
        }
      }
      _audioClockMs = 0;

      if (deviceVersion > 30) {
        _aesKey = V380Crypto.generateMediaKey(authTicket);
      }

      return StreamLoginResult(
        success: true,
        communicationVersion: communicationVersion,
        width: frameWidth,
        height: frameHeight,
      );
    } catch (e) {
      return StreamLoginResult(
        success: false,
        message: 'Stream login error: $e',
      );
    }
  }

  Future<bool> startStream() async {
    final sock = _streamSocket;
    if (sock == null) return false;
    try {
      final cmd303 = Uint8List(256);
      writeUint32LE(cmd303, 0, 303);
      writeUint16LE(cmd303, 4, 0x3001);
      sock.add(cmd303);
      await sock.flush();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> receiveLoop({
    required void Function(FrameData videoFrame) onVideoFrame,
    required void Function(FrameData audioFrame) onAudioFrame,
    void Function(String info)? onStatusLog,
  }) async {
    final reader = _streamReader;
    if (reader == null) return;

    final bool needDecrypt = deviceVersion > 30;
    final frameFrags = BytesBuilder(copy: false);
    int frameTotal = 0;
    int nextFragment = 0;
    int frameStartType = 0;
    bool assemblingFrame = false;

    while (!_stopped && !reader.isClosed) {
      final sync = await reader.readByte(timeout: const Duration(seconds: 6));
      if (sync == null) {
        onStatusLog?.call('Timeout membaca paket stream, menyambung ulang...');
        break;
      }
      if (sync != 0x7F) {
        continue;
      }

      final rest11 = await reader.readExact(
        11,
        timeout: const Duration(seconds: 6),
      );
      if (rest11 == null || rest11.length < 11) {
        break;
      }

      // Header 12 bytes total: [0]=0x7F, rest11[0..10] correspond to header[1..11]
      final type = rest11[0];
      final totalFrame = readUint16LE(rest11, 2); // header offset 3
      final curFrame = readUint16LE(rest11, 4);   // header offset 5
      final payLen = readUint16LE(rest11, 6);     // header offset 7

      if (payLen == 0 ||
          payLen > 20000 ||
          totalFrame == 0 ||
          curFrame >= totalFrame) {
        continue;
      }

      final fragPayload = await reader.readExact(
        payLen,
        timeout: const Duration(seconds: 6),
      );
      if (fragPayload == null || fragPayload.length < payLen) {
        break;
      }

      if (type == 0x5B) {
        // Keepalive / metadata packet
        continue;
      }

      if (curFrame == 0 ||
          !assemblingFrame ||
          totalFrame != frameTotal ||
          curFrame != nextFragment) {
        frameFrags.clear();
        frameTotal = totalFrame;
        nextFragment = 0;
        frameStartType = type;
        assemblingFrame = true;
      }

      frameFrags.add(fragPayload);
      nextFragment = curFrame + 1;

      if (curFrame != totalFrame - 1) continue;

      final full = frameFrags.takeBytes();
      assemblingFrame = false;
      if (full.length < 16) continue;

      _handleAsMediaFrame(
        rawType: frameStartType,
        full: full,
        needDecrypt: needDecrypt,
        onVideoFrame: onVideoFrame,
        onAudioFrame: onAudioFrame,
      );
    }
  }

  void _handleAsMediaFrame({
    required int rawType,
    required Uint8List full,
    required bool needDecrypt,
    required void Function(FrameData videoFrame) onVideoFrame,
    required void Function(FrameData audioFrame) onAudioFrame,
  }) {
    final outerFrameId = full.length >= 4 ? readUint32LE(full, 0) : 0;
    final outerFrameType = full.length >= 6 ? readUint16LE(full, 4) : 0;
    final outerFrameRate = full.length >= 8 ? readUint16LE(full, 6) : 0;
    final outerTimestamp = full.length >= 16 ? readUint64LE(full, 8) : 0;

    if (rawType == 0x1A) {
      if (full.length < 16) return;
      final payload = Uint8List.fromList(Uint8List.sublistView(full, 16));
      if (needDecrypt && payload.length >= 16) {
        if (communicationVersion == 21) {
          V380Crypto.decryptMediaPre2k(payload, _aesKey, mode: 1);
        } else {
          V380Crypto.decryptAudioFrame(payload, _aesKey);
        }
      }
      onAudioFrame(
        FrameData(
          rawType: rawType,
          frameId: outerFrameId,
          frameType: outerFrameType,
          frameRate: outerFrameRate,
          timestamp: outerTimestamp,
          codec: VideoCodec.unknown,
          payload: payload,
        ),
      );
      return;
    }

    if (rawType == 0x16) {
      final isImaAdpcm =
          audioBits == 16 || (full.length == 272 && deviceVersion > 30);
      final headerLen = isImaAdpcm ? 16 : 20;
      Uint8List audioPayload = full.length > headerLen
          ? Uint8List.fromList(Uint8List.sublistView(full, headerLen))
          : Uint8List.fromList(full);
      if (audioPayload.isEmpty) return;
      if (needDecrypt && audioPayload.length >= 16) {
        if (communicationVersion == 21) {
          V380Crypto.decryptMediaPre2k(audioPayload, _aesKey, mode: 1);
        } else {
          V380Crypto.decryptAudioFrame(audioPayload, _aesKey);
        }
      }
      if (isImaAdpcm && audioPayload.length == 256) {
        audioPayload = V380AudioCodec.decodeImaAdpcmBlockToAlaw(audioPayload);
      }
      final ts = _audioClockMs.toInt();
      _audioClockMs += audioPayload.length / 8.0;
      onAudioFrame(
        FrameData(
          rawType: rawType,
          frameId: 0,
          frameType: 0,
          frameRate: 0,
          timestamp: ts,
          codec: VideoCodec.unknown,
          payload: audioPayload,
        ),
      );
      return;
    }

    final normalizedPayload = V380NalParser.tryExtractVideoPayload(
      full,
      needDecrypt: needDecrypt,
      communicationVersion: communicationVersion,
      aesKey: _aesKey,
    );
    if (normalizedPayload == null || normalizedPayload.isEmpty) {
      return;
    }

    _detectedCodec = V380NalParser.detectVideoCodec(
      normalizedPayload,
      currentCodec: _detectedCodec,
    );

    onVideoFrame(
      FrameData(
        rawType: rawType,
        frameId: outerFrameId,
        frameType: outerFrameType,
        frameRate: outerFrameRate,
        timestamp: outerTimestamp,
        codec: _detectedCodec,
        payload: normalizedPayload,
      ),
    );
  }

  Future<bool> sendControl(V380ControlCommand command) async {
    final sock = _streamSocket;
    if (sock == null || _stopped) return false;
    try {
      sock.add(V380Commands.payloadFor(command));
      await sock.flush();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> closeStreamSocket() async {
    await _streamReader?.dispose();
    _streamReader = null;
    final sock = _streamSocket;
    _streamSocket = null;
    if (sock != null) {
      try {
        sock.destroy();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await closeStreamSocket();
  }
}

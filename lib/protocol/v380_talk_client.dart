import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'byte_utils.dart';
import 'v380_audio_codec.dart';
import 'v380_client.dart';
import 'v380_crypto.dart';

class TalkConnectResult {
  final bool success;
  final String message;

  const TalkConnectResult({
    required this.success,
    this.message = '',
  });
}

class V380TalkClient {
  static const int cmdTalkLogin = 377;
  static const int cmdTalkReply = 477;
  static const int cmdAudioFrame = 180;
  static const int cmdKeepAlive = 188;
  static const int _pcmBytesPerBlock = V380ImaAdpcmEncoder.samplesPerBlock * 2;

  final String ip;
  final int port;
  final int deviceId;
  final String username;
  final String password;
  final void Function()? onDisconnected;

  int authTicket;
  int deviceVersion;

  Socket? _socket;
  StreamSubscription<Uint8List>? _socketSub;
  Timer? _keepAliveTimer;
  Uint8List? _mediaKey;

  final V380ImaAdpcmEncoder _encoder = V380ImaAdpcmEncoder();
  final List<int> _pcmBuffer = <int>[];
  int _frameId = 0;
  bool _closed = false;
  DateTime _lastKeepAlive = DateTime.now();

  V380TalkClient({
    required this.ip,
    required this.port,
    required this.deviceId,
    required this.username,
    required this.password,
    this.authTicket = 0,
    this.deviceVersion = 0,
    this.onDisconnected,
  });

  bool get isConnected => _socket != null && !_closed;

  static Uint8List buildTalkRequestPacket({
    required int deviceId,
    required int authTicket,
  }) {
    final buf = Uint8List(256);
    writeUint32LE(buf, 0, cmdTalkLogin);
    writeUint32LE(buf, 4, deviceId);
    writeUint32LE(buf, 8, authTicket);
    writeUint32LE(buf, 12, 1);
    return buf;
  }

  static Uint8List buildAudioFramePacket(
    Uint8List payload256, {
    required int frameId,
  }) {
    final pkt = Uint8List(16 + payload256.length);
    writeUint32LE(pkt, 0, cmdAudioFrame);
    pkt[4] = 1;
    pkt[5] = 0;
    pkt[6] = 0x16;
    writeUint16LE(pkt, 13, payload256.length);
    pkt[15] = frameId & 0xFF;
    pkt.setRange(16, 16 + payload256.length, payload256);
    return pkt;
  }

  static Uint8List buildKeepAlivePacket() {
    final pkt = Uint8List(16);
    writeUint32LE(pkt, 0, cmdKeepAlive);
    return pkt;
  }

  Future<TalkConnectResult> connect() async {
    _closed = false;
    _encoder.reset();
    _pcmBuffer.clear();
    _frameId = 0;

    if (authTicket <= 0 || deviceVersion <= 0) {
      final authClient = V380Client(
        ip: ip,
        port: port,
        deviceId: deviceId,
        username: username,
        password: password,
        streamQuality: 0,
      );
      final auth = await authClient.getAuthTicket();
      if (!auth.success) {
        return TalkConnectResult(
          success: false,
          message: auth.message.isNotEmpty
              ? auth.message
              : 'Autentikasi mikrofon ke kamera gagal.',
        );
      }
      authTicket = auth.authTicket;
      deviceVersion = auth.deviceVersion;
    }

    Socket? sock;
    try {
      sock = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 5),
      );
      sock.setOption(SocketOption.tcpNoDelay, true);
      _socket = sock;

      final handshakeBuffer = <int>[];
      final handshakeCompleter = Completer<Uint8List?>();

      _socketSub = sock.listen(
        (Uint8List chunk) {
          if (!handshakeCompleter.isCompleted) {
            handshakeBuffer.addAll(chunk);
            if (handshakeBuffer.length >= 16) {
              handshakeCompleter.complete(
                Uint8List.fromList(handshakeBuffer.sublist(0, 16)),
              );
              handshakeBuffer.clear();
            }
          }
          // After handshake, drain incoming responses so socket receive buffers stay empty.
        },
        onError: (_) {
          if (!handshakeCompleter.isCompleted) {
            handshakeCompleter.complete(null);
          } else {
            _handleUnexpectedDrop();
          }
        },
        onDone: () {
          if (!handshakeCompleter.isCompleted) {
            handshakeCompleter.complete(null);
          } else {
            _handleUnexpectedDrop();
          }
        },
        cancelOnError: true,
      );

      sock.add(
        buildTalkRequestPacket(
          deviceId: deviceId,
          authTicket: authTicket,
        ),
      );
      await sock.flush();

      final reply = await handshakeCompleter.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => null,
      );

      if (reply == null || reply.length < 8) {
        await close();
        return const TalkConnectResult(
          success: false,
          message: 'Kamera tidak merespons permintaan mikrofon.',
        );
      }

      final respCmd = readUint32LE(reply, 0);
      final result = readInt32LE(reply, 4);
      if (respCmd != cmdTalkReply || (result != 1001 && result != 1000)) {
        await close();
        return TalkConnectResult(
          success: false,
          message:
              'Kamera menolak sesi bicara (cmd=$respCmd, kode=$result).',
        );
      }

      _mediaKey = deviceVersion > 30
          ? V380Crypto.generateMediaKey(authTicket)
          : null;
      _lastKeepAlive = DateTime.now();
      _keepAliveTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _sendKeepAliveIfNeeded(),
      );

      return const TalkConnectResult(success: true);
    } on SocketException catch (e) {
      await close();
      return TalkConnectResult(
        success: false,
        message: 'Gagal terhubung ke mikrofon kamera (${e.message}).',
      );
    } catch (e) {
      await close();
      return TalkConnectResult(
        success: false,
        message: 'Gagal membuka jalur bicara: $e',
      );
    }
  }

  void _sendKeepAliveIfNeeded() {
    final sock = _socket;
    if (_closed || sock == null) return;
    final now = DateTime.now();
    if (now.difference(_lastKeepAlive) < const Duration(seconds: 3)) return;
    try {
      sock.add(buildKeepAlivePacket());
      _lastKeepAlive = now;
    } catch (_) {
      _handleUnexpectedDrop();
    }
  }

  void feedPcm16Bytes(Uint8List pcmBytes) {
    final sock = _socket;
    if (_closed || sock == null || pcmBytes.isEmpty) return;

    _pcmBuffer.addAll(pcmBytes);
    int offset = 0;
    final samples = Int16List(V380ImaAdpcmEncoder.samplesPerBlock);

    while (offset + _pcmBytesPerBlock <= _pcmBuffer.length) {
      for (int i = 0; i < V380ImaAdpcmEncoder.samplesPerBlock; i++) {
        final idx = offset + i * 2;
        int sample = _pcmBuffer[idx] | (_pcmBuffer[idx + 1] << 8);
        if ((sample & 0x8000) != 0) sample -= 0x10000;
        samples[i] = sample;
      }
      offset += _pcmBytesPerBlock;

      _sendKeepAliveIfNeeded();
      final payload = _encoder.encodeBlock(samples);
      final key = _mediaKey;
      if (key != null) {
        V380Crypto.encryptAudioFrame(payload, key);
      }

      final packet = buildAudioFramePacket(payload, frameId: _frameId);
      _frameId = (_frameId + 1) & 0xFF;

      try {
        sock.add(packet);
      } catch (_) {
        _handleUnexpectedDrop();
        break;
      }
    }

    if (offset > 0) {
      _pcmBuffer.removeRange(0, offset);
    }
  }

  void _handleUnexpectedDrop() {
    if (_closed) return;
    _cleanupSocket();
    onDisconnected?.call();
  }

  void _cleanupSocket() {
    _closed = true;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _pcmBuffer.clear();
    _socketSub?.cancel();
    _socketSub = null;
    final sock = _socket;
    _socket = null;
    if (sock != null) {
      try {
        sock.destroy();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    _cleanupSocket();
  }
}

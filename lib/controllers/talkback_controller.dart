import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import '../models/camera_config.dart';
import '../protocol/v380_talk_client.dart';

enum TalkbackState { idle, connecting, talking }

class TalkbackController extends ChangeNotifier {
  final AudioRecorder _recorder = AudioRecorder();
  V380TalkClient? _client;
  StreamSubscription<Uint8List>? _micSub;
  TalkbackState _state = TalkbackState.idle;
  bool _disposed = false;

  TalkbackState get state => _state;
  bool get isConnecting => _state == TalkbackState.connecting;
  bool get isTalking => _state == TalkbackState.talking;
  bool get isActive => _state != TalkbackState.idle;

  Future<String?> start(
    CameraConfig config, {
    int authTicket = 0,
    int sessionId = 0,
    int deviceVersion = 0,
    bool useCloudRelay = false,
    String relayIp = '',
  }) async {
    if (_disposed) return 'Controller sudah ditutup.';
    if (config.useCustomRtsp) {
      return 'Bicara dua arah hanya tersedia untuk mode langsung V380 (port 8800).';
    }
    if (_state != TalkbackState.idle) {
      return null;
    }

    bool granted = false;
    try {
      granted = await _recorder.hasPermission();
    } catch (e) {
      return 'Gagal memeriksa izin mikrofon: $e';
    }
    if (!granted) {
      return 'Izin mikrofon ditolak. Aktifkan izin mikrofon untuk berbicara ke CCTV.';
    }
    if (_disposed) return null;

    _state = TalkbackState.connecting;
    notifyListeners();

    final targetIp = (useCloudRelay && relayIp.trim().isNotEmpty)
        ? relayIp.trim()
        : config.ip;
    final client = V380TalkClient(
      ip: targetIp,
      port: config.port,
      deviceId: config.deviceId,
      username: config.username,
      password: config.password,
      authTicket: authTicket,
      sessionId: sessionId,
      deviceVersion: deviceVersion,
      useCloudRelay: useCloudRelay,
      hdQuality: config.hdQuality,
      onDisconnected: _handleUnexpectedDisconnect,
    );
    _client = client;

    final conn = await client.connect();
    if (_disposed || _state != TalkbackState.connecting) {
      await client.close();
      if (identical(_client, client)) _client = null;
      return null;
    }
    if (!conn.success) {
      await _teardown();
      return conn.message.isNotEmpty
          ? conn.message
          : 'Gagal membuka sesi bicara ke kamera.';
    }

    try {
      const recordConfig = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 8000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
        ),
      );

      final stream = await _recorder.startStream(recordConfig);
      if (_disposed || _state != TalkbackState.connecting) {
        await _teardown();
        return null;
      }

      _micSub = stream.listen(
        (Uint8List chunk) {
          if (!_disposed && _state == TalkbackState.talking) {
            _client?.feedPcm16Bytes(chunk);
          }
        },
        onError: (_) => stop(),
        onDone: () => stop(),
        cancelOnError: true,
      );

      _state = TalkbackState.talking;
      notifyListeners();
      return null;
    } catch (e) {
      await _teardown();
      return 'Gagal mengaktifkan mikrofon HP: $e';
    }
  }

  void _handleUnexpectedDisconnect() {
    if (_disposed || _state == TalkbackState.idle) return;
    stop();
  }

  Future<void> _teardown() async {
    final sub = _micSub;
    _micSub = null;
    await sub?.cancel();

    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}

    final client = _client;
    _client = null;
    await client?.close();

    _state = TalkbackState.idle;
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> stop() async {
    if (_state == TalkbackState.idle && _client == null && _micSub == null) {
      return;
    }
    await _teardown();
  }

  @override
  void dispose() {
    _disposed = true;
    _micSub?.cancel();
    _micSub = null;
    _client?.close();
    _client = null;
    try {
      _recorder.stop();
    } catch (_) {}
    _recorder.dispose();
    super.dispose();
  }
}

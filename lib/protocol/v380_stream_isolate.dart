import 'dart:async';
import 'dart:isolate';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import 'local_rtsp_server.dart';
import 'v380_client.dart';
import 'v380_commands.dart';

class V380StreamIsolate {
  final StreamController<StreamStatus> _statusController =
      StreamController<StreamStatus>.broadcast();
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _commandPort;
  bool _disposed = false;

  Stream<StreamStatus> get statusStream => _statusController.stream;

  Future<void> start(CameraConfig config) async {
    await stop();
    if (_disposed) return;

    _receivePort = ReceivePort();
    _receivePort!.listen((dynamic msg) {
      if (msg is SendPort) {
        _commandPort = msg;
      } else if (msg is Map<String, dynamic>) {
        final phaseIndex = msg['phase'] as int? ?? 0;
        final codecIndex = msg['codec'] as int? ?? 0;
        final status = StreamStatus(
          phase: StreamPhase.values[phaseIndex],
          message: msg['message'] as String? ?? '',
          rtspUrl: msg['rtspUrl'] as String?,
          codec: VideoCodec.values[codecIndex],
          width: msg['width'] as int? ?? 0,
          height: msg['height'] as int? ?? 0,
          fps: msg['fps'] as int? ?? 0,
          deviceVersion: msg['deviceVersion'] as int? ?? 0,
          authTicket: msg['authTicket'] as int? ?? 0,
          keyframeSeq: msg['keyframeSeq'] as int? ?? 0,
        );
        if (!_statusController.isClosed) {
          _statusController.add(status);
        }
      }
    });

    _isolate = await Isolate.spawn(
      _isolateEntry,
      <String, dynamic>{
        'replyPort': _receivePort!.sendPort,
        'ip': config.ip,
        'port': config.port,
        'deviceId': config.deviceId,
        'username': config.username,
        'password': config.password,
        'hdQuality': config.hdQuality,
      },
      debugName: 'v380_${config.deviceId}',
    );
  }

  void sendControl(V380ControlCommand command) {
    _commandPort?.send(<String, dynamic>{
      'type': 'control',
      'command': command.index,
    });
  }

  void setQuality(bool hd) {
    _commandPort?.send(<String, dynamic>{
      'type': 'quality',
      'hd': hd,
    });
  }

  void triggerReconnect() {
    _commandPort?.send(<String, dynamic>{'type': 'reconnect'});
  }

  void gateForFreshKeyframe() {
    _commandPort?.send(<String, dynamic>{'type': 'gate_keyframe'});
  }

  Future<void> stop() async {
    _commandPort?.send(<String, dynamic>{'type': 'stop'});
    _commandPort = null;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _receivePort?.close();
    _receivePort = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _statusController.close();
  }
}

Future<void> _isolateEntry(Map<String, dynamic> args) async {
  final replyPort = args['replyPort'] as SendPort;
  final ip = args['ip'] as String;
  final port = args['port'] as int;
  final deviceId = args['deviceId'] as int;
  final username = args['username'] as String;
  final password = args['password'] as String;
  bool hdQuality = args['hdQuality'] as bool;

  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  final rtspServer = LocalRtspServer();
  await rtspServer.start();

  bool stopped = false;
  V380Client? activeClient;

  void emitStatus({
    required StreamPhase phase,
    String message = '',
    String? rtspUrl,
    VideoCodec codec = VideoCodec.unknown,
    int width = 0,
    int height = 0,
    int fps = 0,
    int deviceVersion = 0,
    int authTicket = 0,
    int keyframeSeq = 0,
  }) {
    replyPort.send(<String, dynamic>{
      'phase': phase.index,
      'message': message,
      'rtspUrl': rtspUrl,
      'codec': codec.index,
      'width': width,
      'height': height,
      'fps': fps,
      'deviceVersion': deviceVersion,
      'authTicket': authTicket,
      'keyframeSeq': keyframeSeq,
    });
  }

  cmdPort.listen((dynamic msg) async {
    if (msg is! Map<String, dynamic>) return;
    final type = msg['type'] as String?;
    if (type == 'stop') {
      stopped = true;
      await activeClient?.stop();
    } else if (type == 'control') {
      final idx = msg['command'] as int? ?? 0;
      if (idx >= 0 && idx < V380ControlCommand.values.length) {
        await activeClient?.sendControl(V380ControlCommand.values[idx]);
      }
    } else if (type == 'quality') {
      hdQuality = msg['hd'] as bool? ?? true;
      await activeClient?.closeStreamSocket();
    } else if (type == 'reconnect') {
      await activeClient?.closeStreamSocket();
    } else if (type == 'gate_keyframe') {
      rtspServer.gateSessionsForNextKeyframe();
    }
  });

  while (!stopped) {
    final client = V380Client(
      ip: ip,
      port: port,
      deviceId: deviceId,
      username: username,
      password: password,
      streamQuality: hdQuality ? 1 : 0,
    );
    activeClient = client;

    emitStatus(
      phase: StreamPhase.authenticating,
      message: 'Autentikasi ke $ip:$port...',
    );

    final auth = await client.getAuthTicket();
    if (stopped) break;

    if (!auth.success) {
      if (auth.isFatalAuthError) {
        emitStatus(
          phase: StreamPhase.authError,
          message: auth.message,
        );
        break;
      }
      emitStatus(
        phase: StreamPhase.reconnecting,
        message: auth.message,
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      continue;
    }

    emitStatus(
      phase: StreamPhase.connecting,
      message: 'Membuka sesi stream...',
      deviceVersion: auth.deviceVersion,
      authTicket: auth.authTicket,
    );

    final login = await client.streamLogin();
    if (stopped) break;
    if (!login.success) {
      emitStatus(
        phase: StreamPhase.reconnecting,
        message: login.message,
        deviceVersion: auth.deviceVersion,
        authTicket: auth.authTicket,
      );
      await client.closeStreamSocket();
      await Future<void>.delayed(const Duration(seconds: 2));
      continue;
    }

    rtspServer.setDimensions(login.width, login.height);

    final started = await client.startStream();
    if (stopped) break;
    if (!started) {
      emitStatus(
        phase: StreamPhase.reconnecting,
        message: 'Gagal memulai stream video.',
      );
      await client.closeStreamSocket();
      await Future<void>.delayed(const Duration(seconds: 2));
      continue;
    }

    emitStatus(
      phase: StreamPhase.buffering,
      message: 'Menunggu keyframe pertama...',
      width: login.width,
      height: login.height,
      deviceVersion: auth.deviceVersion,
      authTicket: auth.authTicket,
    );

    bool notifiedStreaming = false;
    int frameCountInWindow = 0;
    DateTime lastFpsUpdate = DateTime.now();
    int currentFps = 0;
    int lastEmittedKeyframeSeq = 0;

    await client.receiveLoop(
      onVideoFrame: (frame) {
        rtspServer.pushVideo(frame);
        frameCountInWindow++;
        final now = DateTime.now();
        final elapsedMs = now.difference(lastFpsUpdate).inMilliseconds;
        bool emittedThisFrame = false;
        if (elapsedMs >= 1000) {
          currentFps = (frameCountInWindow * 1000 / elapsedMs).round();
          frameCountInWindow = 0;
          lastFpsUpdate = now;
          if (notifiedStreaming) {
            lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
            emitStatus(
              phase: StreamPhase.streaming,
              message: 'Live',
              rtspUrl: rtspServer.rtspUrl,
              codec: rtspServer.codec,
              width: login.width,
              height: login.height,
              fps: currentFps,
              deviceVersion: auth.deviceVersion,
              authTicket: auth.authTicket,
              keyframeSeq: lastEmittedKeyframeSeq,
            );
            emittedThisFrame = true;
          }
        }

        if (!notifiedStreaming && rtspServer.isReady) {
          notifiedStreaming = true;
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitStatus(
            phase: StreamPhase.streaming,
            message: 'Live',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            width: login.width,
            height: login.height,
            fps: frame.frameRate > 0 ? frame.frameRate : currentFps,
            deviceVersion: auth.deviceVersion,
            authTicket: auth.authTicket,
            keyframeSeq: lastEmittedKeyframeSeq,
          );
        } else if (notifiedStreaming &&
            !emittedThisFrame &&
            rtspServer.keyframeSeq > lastEmittedKeyframeSeq) {
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitStatus(
            phase: StreamPhase.streaming,
            message: 'Live',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            width: login.width,
            height: login.height,
            fps: currentFps,
            deviceVersion: auth.deviceVersion,
            authTicket: auth.authTicket,
            keyframeSeq: lastEmittedKeyframeSeq,
          );
        }
      },
      onAudioFrame: (frame) {
        rtspServer.pushAudio(frame);
      },
    );

    await client.closeStreamSocket();
    rtspServer.resetForReconnect();
    if (stopped) break;

    emitStatus(
      phase: StreamPhase.reconnecting,
      message: 'Koneksi stream terputus, menyambung ulang...',
    );
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  await rtspServer.dispose();
  cmdPort.close();
}

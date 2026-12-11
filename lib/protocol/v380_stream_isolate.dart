import 'dart:async';
import 'dart:isolate';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import 'camera_stream_isolate.dart';
import 'local_rtsp_server.dart';
import 'v380_client.dart';
import 'v380_cloud_dispatch.dart';
import 'v380_commands.dart';

class V380StreamIsolate implements CameraStreamIsolate {
  final StreamController<StreamStatus> _statusController =
      StreamController<StreamStatus>.broadcast();
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _commandPort;
  bool _disposed = false;

  @override
  Stream<StreamStatus> get statusStream => _statusController.stream;

  @override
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
        final routeIndex = msg['activeRoute'] as int? ?? 0;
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
          sessionId: msg['sessionId'] as int? ?? 0,
          keyframeSeq: msg['keyframeSeq'] as int? ?? 0,
          activeRoute: ActiveRoute.values[routeIndex],
          activeRelayIp: msg['activeRelayIp'] as String? ?? '',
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
        'connectionMode': config.connectionMode.index,
      },
      debugName: 'v380_${config.deviceId}',
    );
  }

  @override
  void sendControl(V380ControlCommand command) {
    _commandPort?.send(<String, dynamic>{
      'type': 'control',
      'command': command.index,
    });
  }

  @override
  void setQuality(bool hd) {
    _commandPort?.send(<String, dynamic>{
      'type': 'quality',
      'hd': hd,
    });
  }

  @override
  void triggerReconnect() {
    _commandPort?.send(<String, dynamic>{'type': 'reconnect'});
  }

  @override
  void gateForFreshKeyframe() {
    _commandPort?.send(<String, dynamic>{'type': 'gate_keyframe'});
  }

  @override
  Future<void> stop() async {
    _commandPort?.send(<String, dynamic>{'type': 'stop'});
    _commandPort = null;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _receivePort?.close();
    _receivePort = null;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _statusController.close();
  }
}

Future<void> _isolateEntry(Map<String, dynamic> args) async {
  final replyPort = args['replyPort'] as SendPort;
  final ip = (args['ip'] as String).trim();
  final port = args['port'] as int;
  final deviceId = args['deviceId'] as int;
  final username = args['username'] as String;
  final password = args['password'] as String;
  bool hdQuality = args['hdQuality'] as bool;
  final modeIdx = args['connectionMode'] as int? ?? 0;
  final mode = (modeIdx >= 0 && modeIdx < ConnectionMode.values.length)
      ? ConnectionMode.values[modeIdx]
      : ConnectionMode.auto;

  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  final rtspServer = LocalRtspServer();
  await rtspServer.start();

  bool stopped = false;
  V380Client? activeClient;
  String lastWorkingRelayIp = '';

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
    int sessionId = 0,
    int keyframeSeq = 0,
    ActiveRoute activeRoute = ActiveRoute.none,
    String activeRelayIp = '',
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
      'sessionId': sessionId,
      'keyframeSeq': keyframeSeq,
      'activeRoute': activeRoute.index,
      'activeRelayIp': activeRelayIp,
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
    V380Client? client;
    AuthResult? auth;
    ActiveRoute activeRoute = ActiveRoute.none;
    String activeRelayIp = '';

    // 1. Try Direct LAN if allowed and IP is set.
    if (mode != ConnectionMode.cloudRelay && ip.isNotEmpty) {
      final lanClient = V380Client(
        ip: ip,
        port: port,
        deviceId: deviceId,
        username: username,
        password: password,
        streamQuality: hdQuality ? 1 : 0,
        useCloudRelay: false,
      );
      activeClient = lanClient;
      emitStatus(
        phase: StreamPhase.authenticating,
        message: 'Autentikasi LAN ke $ip:$port...',
      );

      final lanAuth = await lanClient.getAuthTicket(
        connectTimeout: mode == ConnectionMode.auto
            ? const Duration(milliseconds: 2200)
            : const Duration(seconds: 5),
      );
      if (stopped) break;

      if (lanAuth.success) {
        client = lanClient;
        auth = lanAuth;
        activeRoute = ActiveRoute.lan;
      } else if (lanAuth.isFatalAuthError) {
        emitStatus(phase: StreamPhase.authError, message: lanAuth.message);
        break;
      } else {
        auth = lanAuth;
      }
    }

    // 2. Fallback to Cloud Relay when allowed.
    if (client == null && mode != ConnectionMode.lanOnly && !stopped) {
      emitStatus(
        phase: StreamPhase.authenticating,
        message: 'Mencari server Cloud Relay...',
      );

      final fetched = await V380CloudDispatch.fetchRelayIps(deviceId);
      if (stopped) break;

      final candidates = <String>[
        if (lastWorkingRelayIp.isNotEmpty) lastWorkingRelayIp,
        ...fetched.where((e) => e != lastWorkingRelayIp),
      ];

      if (candidates.isEmpty && auth == null) {
        auth = const AuthResult(
          success: false,
          message: 'Gagal menghubungi server Cloud Relay V380.',
        );
      }

      for (final relayIp in candidates) {
        if (stopped) break;
        emitStatus(
          phase: StreamPhase.authenticating,
          message: 'Menyambung lewat Cloud Relay ($relayIp)...',
        );

        final relayClient = V380Client(
          ip: relayIp,
          port: port,
          deviceId: deviceId,
          username: username,
          password: password,
          streamQuality: hdQuality ? 1 : 0,
          useCloudRelay: true,
        );
        activeClient = relayClient;
        final relayAuth = await relayClient.getAuthTicket(
          connectTimeout: const Duration(seconds: 5),
        );
        if (stopped) break;

        if (relayAuth.success) {
          client = relayClient;
          auth = relayAuth;
          activeRoute = ActiveRoute.cloudRelay;
          activeRelayIp = relayIp;
          lastWorkingRelayIp = relayIp;
          break;
        }
        if (relayAuth.isFatalAuthError) {
          auth = relayAuth;
          break;
        }
        auth = relayAuth;
      }
    }

    if (stopped) break;

    if (client == null || auth == null || !auth.success) {
      if (auth != null && auth.isFatalAuthError) {
        emitStatus(phase: StreamPhase.authError, message: auth.message);
        break;
      }
      emitStatus(
        phase: StreamPhase.reconnecting,
        message: auth?.message.isNotEmpty == true
            ? auth!.message
            : 'Tidak dapat terhubung via LAN maupun Cloud Relay.',
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      continue;
    }

    final validAuth = auth;
    void emitSession({
      required StreamPhase phase,
      String message = '',
      String? rtspUrl,
      VideoCodec codec = VideoCodec.unknown,
      int width = 0,
      int height = 0,
      int fps = 0,
      int keyframeSeq = 0,
    }) {
      emitStatus(
        phase: phase,
        message: message,
        rtspUrl: rtspUrl,
        codec: codec,
        width: width,
        height: height,
        fps: fps,
        deviceVersion: validAuth.deviceVersion,
        authTicket: validAuth.authTicket,
        sessionId: validAuth.sessionId,
        keyframeSeq: keyframeSeq,
        activeRoute: activeRoute,
        activeRelayIp: activeRelayIp,
      );
    }

    emitSession(
      phase: StreamPhase.connecting,
      message: activeRoute == ActiveRoute.cloudRelay
          ? 'Membuka stream via Cloud Relay...'
          : 'Membuka sesi stream...',
    );

    final login = await client.streamLogin();
    if (stopped) break;
    if (!login.success) {
      emitSession(
        phase: StreamPhase.reconnecting,
        message: login.message,
      );
      await client.closeStreamSocket();
      await Future<void>.delayed(const Duration(seconds: 2));
      continue;
    }

    rtspServer.setDimensions(login.width, login.height);

    final started = await client.startStream();
    if (stopped) break;
    if (!started) {
      emitSession(
        phase: StreamPhase.reconnecting,
        message: 'Gagal memulai stream video.',
      );
      await client.closeStreamSocket();
      await Future<void>.delayed(const Duration(seconds: 2));
      continue;
    }

    emitSession(
      phase: StreamPhase.buffering,
      message: 'Menunggu keyframe pertama...',
      width: login.width,
      height: login.height,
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
            emitSession(
              phase: StreamPhase.streaming,
              message: 'Live',
              rtspUrl: rtspServer.rtspUrl,
              codec: rtspServer.codec,
              width: login.width,
              height: login.height,
              fps: currentFps,
              keyframeSeq: lastEmittedKeyframeSeq,
            );
            emittedThisFrame = true;
          }
        }

        if (!notifiedStreaming && rtspServer.isReady) {
          notifiedStreaming = true;
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitSession(
            phase: StreamPhase.streaming,
            message: 'Live',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            width: login.width,
            height: login.height,
            fps: frame.frameRate > 0 ? frame.frameRate : currentFps,
            keyframeSeq: lastEmittedKeyframeSeq,
          );
        } else if (notifiedStreaming &&
            !emittedThisFrame &&
            rtspServer.keyframeSeq > lastEmittedKeyframeSeq) {
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitSession(
            phase: StreamPhase.streaming,
            message: 'Live',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            width: login.width,
            height: login.height,
            fps: currentFps,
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

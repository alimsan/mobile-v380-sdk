import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import '../protocol/camera_stream_isolate.dart';
import '../protocol/local_rtsp_server.dart';
import '../protocol/v380_commands.dart';
import '../protocol/v380_nal_parser.dart';
import 'icam365_stream_client.dart';

class Icam365StreamIsolate implements CameraStreamIsolate {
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
      _icamIsolateEntry,
      <String, dynamic>{
        'replyPort': _receivePort!.sendPort,
        'cloudDeviceId': config.cloudDeviceId,
        'password': config.password,
        'cloudSignalConfig': config.cloudSignalConfig,
        'hdQuality': config.hdQuality,
        'connectionMode': config.connectionMode.index,
      },
      debugName: 'icam365_${config.cloudDeviceId}',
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

Future<void> _icamIsolateEntry(Map<String, dynamic> args) async {
  final replyPort = args['replyPort'] as SendPort;
  final cloudDeviceId = (args['cloudDeviceId'] as String? ?? '').trim();
  final password = args['password'] as String? ?? '';
  final cloudSignalConfig =
      (args['cloudSignalConfig'] as String? ?? '').trim();
  bool hdQuality = args['hdQuality'] as bool? ?? true;
  final modeIdx = args['connectionMode'] as int? ?? 0;
  final mode = (modeIdx >= 0 && modeIdx < ConnectionMode.values.length)
      ? ConnectionMode.values[modeIdx]
      : ConnectionMode.auto;

  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  final rtspServer = LocalRtspServer(includeAudioInSdp: false);
  await rtspServer.start();

  bool stopped = false;
  Icam365StreamClient? activeClient;

  void emitStatus({
    required StreamPhase phase,
    String message = '',
    String? rtspUrl,
    VideoCodec codec = VideoCodec.unknown,
    int keyframeSeq = 0,
    ActiveRoute activeRoute = ActiveRoute.none,
    String activeRelayIp = '',
  }) {
    replyPort.send(<String, dynamic>{
      'phase': phase.index,
      'message': message,
      'rtspUrl': rtspUrl,
      'codec': codec.index,
      'width': 0,
      'height': 0,
      'fps': 0,
      'deviceVersion': 0,
      'authTicket': 0,
      'sessionId': 0,
      'keyframeSeq': keyframeSeq,
      'activeRoute': activeRoute.index,
      'activeRelayIp': activeRelayIp,
    });
  }

  Completer<void>? disconnectCompleter;
  void Function(bool hd)? onQualitySwitch;

    cmdPort.listen((dynamic msg) async {
      if (msg is! Map<String, dynamic>) return;
      switch (msg['type']) {
        case 'stop':
          stopped = true;
          await activeClient?.stop();
          final dc = disconnectCompleter;
          if (dc != null && !dc.isCompleted) {
            dc.complete();
          }
        case 'control':
          final cmdIdx = msg['command'] as int? ?? 0;
          if (cmdIdx >= 0 && cmdIdx < V380ControlCommand.values.length) {
            activeClient?.sendControl(V380ControlCommand.values[cmdIdx]);
          }
        case 'quality':
          hdQuality = msg['hd'] as bool? ?? true;
          final switchHandler = onQualitySwitch;
          if (switchHandler != null) {
            switchHandler(hdQuality);
          } else {
            activeClient?.setQuality(hdQuality);
          }
        case 'reconnect':
          await activeClient?.stop();
          final dc = disconnectCompleter;
          if (dc != null && !dc.isCompleted) {
            dc.complete();
          }
        case 'gate_keyframe':
          rtspServer.gateSessionsForNextKeyframe();
      }
    });

  int attempt = 0;
  while (!stopped) {
    attempt++;
    rtspServer.resetForReconnect();
    emitStatus(
      phase: StreamPhase.connecting,
      message: attempt == 1
          ? 'Negosiasi iCam365 P2P...'
          : 'Menyambung ulang iCam365 (percobaan #$attempt)...',
    );

    disconnectCompleter = Completer<void>();
    bool fatalAuthError = false;
    bool rtspAnnounced = false;
    bool streamingStarted = false;
    ActiveRoute currentRoute = ActiveRoute.none;
    String currentRelayIp = '';
    int lastEmittedKeyframeSeq = 0;
    Uint8List? previousSpsBeforeSwitch;
    DateTime? qualitySwitchRequestedAt;

    onQualitySwitch = (bool hd) {
      previousSpsBeforeSwitch = rtspServer.cachedSps;
      qualitySwitchRequestedAt = DateTime.now();
      rtspServer.resetForReconnect();
      rtspAnnounced = false;
      streamingStarted = false;
      lastEmittedKeyframeSeq = 0;
      activeClient?.setQuality(hd);
      emitStatus(
        phase: StreamPhase.buffering,
        message: hd ? 'Beralih ke HD...' : 'Beralih ke SD...',
        activeRoute: currentRoute,
        activeRelayIp: currentRelayIp,
      );
    };

    final client = Icam365StreamClient(
      deviceUuid: cloudDeviceId,
      devicePassword: password,
      cloudSignalConfig: cloudSignalConfig,
      hdQuality: hdQuality,
      progressiveHdUpgrade: false,
      connectionMode: mode,
      onTransportReady: (route, relayIp) {
        currentRoute = route;
        currentRelayIp = relayIp;
        emitStatus(
          phase: StreamPhase.buffering,
          message: route == ActiveRoute.lan
              ? 'Terhubung LAN UDP ($relayIp), menunggu video...'
              : 'Terhubung TURN Relay ($relayIp), menunggu video...',
          activeRoute: currentRoute,
          activeRelayIp: currentRelayIp,
        );
      },
      onVideoFrame: (frame) {
        if (stopped) return;
        final switchAt = qualitySwitchRequestedAt;
        if (switchAt != null) {
          final isIdr = V380NalParser.hasIdrSlice(frame.payload, frame.codec);
          if (!isIdr) return;
          final nextSps = _extractSpsBytes(frame.payload, frame.codec);
          final elapsedMs = DateTime.now().difference(switchAt).inMilliseconds;
          if (previousSpsBeforeSwitch != null &&
              nextSps != null &&
              _bytesEqual(previousSpsBeforeSwitch, nextSps) &&
              elapsedMs < 1800) {
            return;
          }
          qualitySwitchRequestedAt = null;
          previousSpsBeforeSwitch = null;
        }
        rtspServer.pushVideo(frame);
        if (!rtspAnnounced && rtspServer.isReady) {
          rtspAnnounced = true;
          streamingStarted = true;
          attempt = 0;
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitStatus(
            phase: StreamPhase.streaming,
            message: 'Live Stream iCam365',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            keyframeSeq: rtspServer.keyframeSeq,
            activeRoute: currentRoute,
            activeRelayIp: currentRelayIp,
          );
        } else if (streamingStarted &&
            rtspServer.keyframeSeq > lastEmittedKeyframeSeq) {
          lastEmittedKeyframeSeq = rtspServer.keyframeSeq;
          emitStatus(
            phase: StreamPhase.streaming,
            message: 'Live Stream iCam365',
            rtspUrl: rtspServer.rtspUrl,
            codec: rtspServer.codec,
            keyframeSeq: rtspServer.keyframeSeq,
            activeRoute: currentRoute,
            activeRelayIp: currentRelayIp,
          );
        }
      },
      onAudioFrame: (frame) {
        if (!stopped) rtspServer.pushAudio(frame);
      },
      onAuthFailed: (reason) {
        fatalAuthError = true;
        emitStatus(phase: StreamPhase.authError, message: reason);
        final dc = disconnectCompleter;
        if (dc != null && !dc.isCompleted) {
          dc.complete();
        }
      },
      onDisconnected: (reason) {
        final dc = disconnectCompleter;
        if (!stopped && dc != null && !dc.isCompleted) {
          dc.complete();
        }
      },
    );

    activeClient = client;
    final ok = await client.connectAndStream();
    if (!ok || fatalAuthError || stopped) {
      onQualitySwitch = null;
      await client.stop();
      activeClient = null;
      if (fatalAuthError || stopped) break;
    } else {
      await disconnectCompleter.future;
      onQualitySwitch = null;
      await client.stop();
      activeClient = null;
      if (fatalAuthError || stopped) break;
    }

    final waitSec = attempt < 4 ? (1 << (attempt - 1)) : 8;
    emitStatus(
      phase: StreamPhase.reconnecting,
      message: 'Koneksi iCam365 terputus. Menyambung ulang dalam ${waitSec}d...',
    );
    await Future<void>.delayed(Duration(seconds: waitSec));
  }

  await rtspServer.dispose();
  cmdPort.close();
}

Uint8List? _extractSpsBytes(Uint8List payload, VideoCodec codec) {
  final targetType = codec == VideoCodec.h265 ? 33 : 7;
  for (final nal in V380NalParser.parseNals(payload, codec)) {
    if (nal.nalType == targetType) {
      return nal.bytes;
    }
  }
  return null;
}

bool _bytesEqual(Uint8List? a, Uint8List? b) {
  if (a == null || b == null) return false;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

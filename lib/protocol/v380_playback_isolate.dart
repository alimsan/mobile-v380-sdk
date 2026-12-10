import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/recording_item.dart';
import '../models/stream_status.dart';
import 'byte_utils.dart';
import 'local_rtsp_server.dart';
import 'v380_audio_codec.dart';
import 'v380_crypto.dart';
import 'v380_nal_parser.dart';
import 'v380_playback_client.dart';

class V380PlaybackIsolate {
  final StreamController<PlaybackStatus> _statusController =
      StreamController<PlaybackStatus>.broadcast();
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _commandPort;
  bool _disposed = false;

  Stream<PlaybackStatus> get statusStream => _statusController.stream;

  Future<void> start(
    CameraConfig config,
    RecordingItem item, {
    DateTime? seekTime,
    double speed = 1.0,
    V380PlaybackEndpoint? endpoint,
  }) async {
    await stop();
    if (_disposed) return;

    _receivePort = ReceivePort();
    _receivePort!.listen((dynamic msg) {
      if (msg is SendPort) {
        _commandPort = msg;
      } else if (msg is Map<String, dynamic>) {
        final phaseIdx = msg['phase'] as int? ?? 0;
        final codecIdx = msg['codec'] as int? ?? 0;
        final routeIdx = msg['activeRoute'] as int? ?? 0;
        final status = PlaybackStatus(
          phase: PlaybackPhase.values[phaseIdx],
          message: msg['message'] as String? ?? '',
          rtspUrl: msg['rtspUrl'] as String?,
          codec: VideoCodec.values[codecIdx],
          width: msg['width'] as int? ?? 0,
          height: msg['height'] as int? ?? 0,
          currentTimestampMs: msg['currentTimestampMs'] as int? ?? 0,
          activeRoute: ActiveRoute.values[routeIdx],
          activeRelayIp: msg['activeRelayIp'] as String? ?? '',
          isPaused: msg['isPaused'] as bool? ?? false,
          speed: (msg['speed'] as num?)?.toDouble() ?? 1.0,
          keyframeSeq: msg['keyframeSeq'] as int? ?? 0,
        );
        if (!_statusController.isClosed) {
          _statusController.add(status);
        }
      }
    });

    final startTarget = seekTime ?? item.startTime;
    _isolate = await Isolate.spawn(
      _playbackIsolateEntry,
      <String, dynamic>{
        'replyPort': _receivePort!.sendPort,
        'ip': config.ip,
        'port': config.port,
        'deviceId': config.deviceId,
        'username': config.username,
        'password': config.password,
        'connectionMode': config.connectionMode.index,
        'fileId': item.fileId,
        'startMs': startTarget.millisecondsSinceEpoch,
        'speed': speed,
        if (endpoint != null)
          'endpoint': <String, dynamic>{
            'ip': endpoint.ip,
            'port': endpoint.port,
            'deviceVersion': endpoint.deviceVersion,
            'authTicket': endpoint.authTicket,
            'sessionId': endpoint.sessionId,
            'useCloudRelay': endpoint.useCloudRelay,
            'activeRoute': endpoint.activeRoute.index,
          },
      },
      debugName: 'v380_playback_${config.deviceId}',
    );
  }

  void pause() {
    _commandPort?.send(<String, dynamic>{'type': 'pause'});
  }

  void resume() {
    _commandPort?.send(<String, dynamic>{'type': 'resume'});
  }

  void setSpeed(double speed) {
    _commandPort?.send(<String, dynamic>{'type': 'speed', 'speed': speed});
  }

  Future<void> stop() async {
    _commandPort?.send(<String, dynamic>{'type': 'stop'});
    _commandPort = null;
    await Future<void>.delayed(const Duration(milliseconds: 60));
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

class _QueuedPlaybackFrame {
  final int frameId;
  final int mediaType;
  final int width;
  final int height;
  final int timestampMs;
  final VideoCodec codec;
  final Uint8List payload;

  const _QueuedPlaybackFrame({
    required this.frameId,
    required this.mediaType,
    required this.width,
    required this.height,
    required this.timestampMs,
    required this.codec,
    required this.payload,
  });

  bool get isVideo => mediaType == 40 || mediaType == 41;
  bool get isKeyframe => mediaType == 40;
  bool get isAudio => mediaType == 22;
}

Future<void> _playbackIsolateEntry(Map<String, dynamic> args) async {
  final replyPort = args['replyPort'] as SendPort;
  final ip = (args['ip'] as String).trim();
  final port = args['port'] as int;
  final deviceId = args['deviceId'] as int;
  final username = args['username'] as String;
  final password = args['password'] as String;
  final modeIdx = args['connectionMode'] as int? ?? 0;
  final mode = (modeIdx >= 0 && modeIdx < ConnectionMode.values.length)
      ? ConnectionMode.values[modeIdx]
      : ConnectionMode.auto;
  final fileId = args['fileId'] as int;
  final startTime =
      DateTime.fromMillisecondsSinceEpoch(args['startMs'] as int);
  double speed = ((args['speed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 4.0);

  V380PlaybackEndpoint? initialEndpoint;
  final epMap = args['endpoint'] as Map<String, dynamic>?;
  if (epMap != null) {
    final routeIdx = epMap['activeRoute'] as int? ?? 0;
    initialEndpoint = V380PlaybackEndpoint(
      ip: epMap['ip'] as String,
      port: epMap['port'] as int,
      deviceVersion: epMap['deviceVersion'] as int,
      authTicket: epMap['authTicket'] as int,
      sessionId: epMap['sessionId'] as int,
      useCloudRelay: epMap['useCloudRelay'] as bool,
      activeRoute: ActiveRoute.values[routeIdx],
    );
  }

  final config = CameraConfig(
    id: 'playback_$deviceId',
    name: 'Playback $deviceId',
    ip: ip,
    port: port,
    deviceId: deviceId,
    username: username,
    password: password,
    connectionMode: mode,
  );

  final cmdPort = ReceivePort();
  replyPort.send(cmdPort.sendPort);

  final rtspServer = LocalRtspServer();
  await rtspServer.start();

  bool stopped = false;
  bool isPaused = false;
  Socket? sock;
  BufferedSocketReader? reader;

  int baseTimestampMs = 0;
  int virtualOriginMediaMs = 0;
  int rtpClockBaseMs = 1;
  int wallOriginMs = DateTime.now().millisecondsSinceEpoch;
  int lastRelMediaMs = 0;
  int lastRtpMs = 1;
  int lastCurrentTimestampMs = 0;
  VideoCodec detectedCodec = VideoCodec.unknown;
  int videoWidth = 0;
  int videoHeight = 0;
  ActiveRoute activeRoute = ActiveRoute.none;
  String activeRelayIp = '';

  void emitStatus({
    required PlaybackPhase phase,
    String message = '',
    String? rtspUrl,
  }) {
    replyPort.send(<String, dynamic>{
      'phase': phase.index,
      'message': message,
      'rtspUrl': rtspUrl,
      'codec': detectedCodec.index,
      'width': videoWidth,
      'height': videoHeight,
      'currentTimestampMs': lastCurrentTimestampMs,
      'activeRoute': activeRoute.index,
      'activeRelayIp': activeRelayIp,
      'isPaused': isPaused,
      'speed': speed,
      'keyframeSeq': rtspServer.keyframeSeq,
    });
  }

  void rebaseClock() {
    virtualOriginMediaMs = lastRelMediaMs;
    rtpClockBaseMs = lastRtpMs;
    wallOriginMs = DateTime.now().millisecondsSinceEpoch;
  }

  cmdPort.listen((dynamic msg) async {
    if (msg is! Map<String, dynamic>) return;
    final type = msg['type'] as String?;
    if (type == 'stop') {
      stopped = true;
      final s = sock;
      if (s != null) {
        try {
          s.add(V380PlaybackClient.buildPlaybackStopPacket());
          await s.flush();
        } catch (_) {}
      }
      await reader?.dispose();
      try {
        s?.destroy();
      } catch (_) {}
    } else if (type == 'pause') {
      if (!isPaused) {
        isPaused = true;
        rebaseClock();
        emitStatus(
          phase: PlaybackPhase.paused,
          message: 'Playback dijeda',
          rtspUrl: rtspServer.rtspUrl,
        );
      }
    } else if (type == 'resume') {
      if (isPaused) {
        isPaused = false;
        rebaseClock();
        emitStatus(
          phase: PlaybackPhase.playing,
          message: 'Memutar rekaman',
          rtspUrl: rtspServer.rtspUrl,
        );
      }
    } else if (type == 'speed') {
      final nextSpeed =
          ((msg['speed'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 4.0);
      if ((nextSpeed - speed).abs() > 0.01) {
        rebaseClock();
        speed = nextSpeed;
        emitStatus(
          phase: isPaused ? PlaybackPhase.paused : PlaybackPhase.playing,
          message: 'Kecepatan ${speed}x',
          rtspUrl: rtspServer.rtspUrl,
        );
      }
    }
  });

  try {
    V380PlaybackEndpoint? endpoint = initialEndpoint;
    if (endpoint == null) {
      emitStatus(
        phase: PlaybackPhase.authenticating,
        message: 'Autentikasi kamera...',
      );
      final auth = await V380PlaybackClient.authenticate(config);
      if (stopped) return;
      if (auth.endpoint == null) {
        emitStatus(
          phase: auth.isAuthError
              ? PlaybackPhase.authError
              : PlaybackPhase.error,
          message: auth.error ?? 'Gagal autentikasi.',
        );
        return;
      }
      endpoint = auth.endpoint!;
    }

    Future<({bool opened, bool needReauth, String? error})> openSession(
      V380PlaybackEndpoint ep,
    ) async {
      activeRoute = ep.activeRoute;
      activeRelayIp = ep.useCloudRelay ? ep.ip : '';
      emitStatus(
        phase: PlaybackPhase.opening,
        message: 'Membuka rekaman...',
      );

      final s = await Socket.connect(
        ep.ip,
        ep.port,
        timeout: const Duration(seconds: 6),
      );
      s.setOption(SocketOption.tcpNoDelay, true);
      sock = s;
      reader = BufferedSocketReader(s);

      s.add(
        V380PlaybackClient.buildPlaybackOpenPacket(
          deviceId: deviceId,
          port: ep.port,
          authTicket: ep.authTicket,
          fileId: fileId,
          startTime: startTime,
          useCloudRelay: ep.useCloudRelay,
        ),
      );
      await s.flush();

      final resp463 = await V380PlaybackClient.readCommandBlock(
        reader!,
        64,
        timeout: const Duration(seconds: 8),
      );
      if (resp463 == null) {
        return (
          opened: false,
          needReauth: false,
          error: 'Gagal menerima respon buka rekaman.',
        );
      }

      final parsed = V380PlaybackClient.parsePlaybackOpenResponse(resp463);
      if (!parsed.success) {
        return (
          opened: false,
          needReauth: parsed.resultCode == -12 || parsed.resultCode == -5,
          error: 'Kamera menolak pemutaran rekaman (kode=${parsed.resultCode}).',
        );
      }

      if (parsed.width > 0 && parsed.height > 0) {
        videoWidth = parsed.width;
        videoHeight = parsed.height;
        rtspServer.setDimensions(videoWidth, videoHeight);
      }
      return (opened: true, needReauth: false, error: null);
    }

    var openRes = await openSession(endpoint);
    if (!openRes.opened && openRes.needReauth && initialEndpoint != null && !stopped) {
      await reader?.dispose();
      reader = null;
      try {
        sock?.destroy();
      } catch (_) {}
      sock = null;

      final reauth = await V380PlaybackClient.authenticate(config);
      if (reauth.endpoint != null && !stopped) {
        endpoint = reauth.endpoint!;
        openRes = await openSession(endpoint);
      }
    }

    if (!openRes.opened) {
      if (!stopped) {
        emitStatus(
          phase: PlaybackPhase.error,
          message: openRes.error ?? 'Gagal membuka file rekaman.',
        );
      }
      return;
    }

    final activeReader = reader!;

    final needDecrypt = endpoint.deviceVersion > 30;
    final aesKey = V380Crypto.generateMediaKey(endpoint.authTicket);
    final assembler = V380PlaybackStreamAssembler();
    final frameQueue = Queue<_QueuedPlaybackFrame>();

    bool socketClosed = false;
    bool sentFirstKeyframe = false;
    bool rtspBufferingNotified = false;
    int chunksSinceAck = 0;
    int totalChunksReceived = 0;
    DateTime lastDataAt = DateTime.now();

    void maybeSendAck() {
      if (stopped || isPaused || socketClosed || sock == null) return;
      if (chunksSinceAck >= 150 && frameQueue.length < 70) {
        chunksSinceAck = 0;
        try {
          sock!.add(
            V380PlaybackClient.buildPlaybackControlPacket(
              action: 2,
              fileId: fileId,
              window: 200,
              framesReceived: assembler.framesParsed,
              chunksReceived: totalChunksReceived,
            ),
          );
        } catch (_) {}
      }
    }

    void processIncomingBytes(Uint8List data) {
      if (stopped || data.isEmpty) return;
      lastDataAt = DateTime.now();
      final prevChunks = assembler.chunksReceived;
      final frames = assembler.addBytes(data);
      final deltaChunks = assembler.chunksReceived - prevChunks;
      if (deltaChunks > 0) {
        totalChunksReceived += deltaChunks;
        chunksSinceAck += deltaChunks;
      }

      for (final f in frames) {
        if (f.isVideo) {
          final payload = Uint8List.fromList(f.payload);
          if (needDecrypt && payload.length >= 16) {
            V380Crypto.decryptVideoFrame(payload, aesKey);
          }
          detectedCodec = V380NalParser.detectVideoCodec(
            payload,
            currentCodec: detectedCodec,
          );
          if (f.width > 0 && f.height > 0) {
            videoWidth = f.width;
            videoHeight = f.height;
            rtspServer.setDimensions(videoWidth, videoHeight);
          }

          if (!sentFirstKeyframe) {
            if (!f.isKeyframe &&
                !V380NalParser.hasIdrSlice(payload, detectedCodec)) {
              continue;
            }
            sentFirstKeyframe = true;
            baseTimestampMs = f.timestampMs;
            lastCurrentTimestampMs = f.timestampMs;
            lastRelMediaMs = 0;
            lastRtpMs = 1;
            wallOriginMs = DateTime.now().millisecondsSinceEpoch;

            rtspServer.pushVideo(
              FrameData(
                rawType: 0x00,
                frameId: f.frameId,
                frameType: f.mediaType,
                frameRate: 25,
                timestamp: 1,
                codec: detectedCodec,
                payload: payload,
              ),
            );
            if (rtspServer.isReady && !rtspBufferingNotified) {
              rtspBufferingNotified = true;
              emitStatus(
                phase: PlaybackPhase.buffering,
                message: 'Menyiapkan video rekaman...',
                rtspUrl: rtspServer.rtspUrl,
              );
            }
            continue;
          }

          frameQueue.add(
            _QueuedPlaybackFrame(
              frameId: f.frameId,
              mediaType: f.mediaType,
              width: f.width,
              height: f.height,
              timestampMs: f.timestampMs,
              codec: detectedCodec,
              payload: payload,
            ),
          );
        } else if (f.isAudio && sentFirstKeyframe) {
          Uint8List payload = Uint8List.fromList(f.payload);
          if (needDecrypt && payload.length >= 16) {
            V380Crypto.decryptAudioFrame(payload, aesKey);
          }
          if (payload.length == 256) {
            payload = V380AudioCodec.decodeImaAdpcmBlockToAlaw(payload);
          }
          if (payload.isEmpty) continue;
          frameQueue.add(
            _QueuedPlaybackFrame(
              frameId: f.frameId,
              mediaType: f.mediaType,
              width: 0,
              height: 0,
              timestampMs: f.timestampMs,
              codec: VideoCodec.unknown,
              payload: payload,
            ),
          );
        }
      }

      maybeSendAck();
    }

    // Kirim perintah start playback (cmd 364 action=1) lalu baca stream via activeReader.
    sock!.add(
      V380PlaybackClient.buildPlaybackControlPacket(
        action: 1,
        fileId: fileId,
        startTime: startTime,
        window: 200,
      ),
    );
    await sock!.flush();

    unawaited(() async {
      try {
        while (!stopped && !activeReader.isClosed) {
          final chunk = await activeReader.readSome(
            maxBytes: 32768,
            timeout: const Duration(milliseconds: 400),
          );
          if (chunk != null && chunk.isNotEmpty) {
            processIncomingBytes(chunk);
          } else if (activeReader.isClosed) {
            break;
          }
        }
      } finally {
        socketClosed = true;
      }
    }());

    // Tunggu I-frame pertama & RTSP READY sebelum mulai pacer.
    final waitKfDeadline = DateTime.now().add(const Duration(seconds: 10));
    while (!stopped &&
        !rtspBufferingNotified &&
        DateTime.now().isBefore(waitKfDeadline)) {
      if (socketClosed && frameQueue.isEmpty && !sentFirstKeyframe) break;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }

    if (stopped) return;
    if (!rtspBufferingNotified) {
      emitStatus(
        phase: PlaybackPhase.error,
        message: 'Tidak ada frame video rekaman yang diterima.',
      );
      return;
    }

    // Tunggu player MPV melakukan PLAY pada LocalRtspServer.
    final waitPlayDeadline = DateTime.now().add(const Duration(seconds: 6));
    while (!stopped &&
        !rtspServer.hasPlayingSession &&
        DateTime.now().isBefore(waitPlayDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (stopped) return;

    wallOriginMs = DateTime.now().millisecondsSinceEpoch;
    emitStatus(
      phase: PlaybackPhase.playing,
      message: 'Memutar rekaman',
      rtspUrl: rtspServer.rtspUrl,
    );

    DateTime lastProgressEmit = DateTime.now();

    while (!stopped) {
      if (isPaused) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }

      if (frameQueue.isEmpty) {
        maybeSendAck();
        final idleMs = DateTime.now().difference(lastDataAt).inMilliseconds;
        if (socketClosed || (idleMs >= 3000 && chunksSinceAck < 150)) {
          emitStatus(
            phase: PlaybackPhase.completed,
            message: 'Rekaman selesai diputar',
            rtspUrl: rtspServer.rtspUrl,
          );
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
        continue;
      }

      final next = frameQueue.first;
      int relMediaMs = next.timestampMs - baseTimestampMs;
      if (relMediaMs < 0) relMediaMs = lastRelMediaMs;

      // Hindari jeda wall-clock berlebihan jika ada lompatan timestamp antar segmen > 2 dtk.
      if (relMediaMs - lastRelMediaMs > 2000) {
        virtualOriginMediaMs += (relMediaMs - lastRelMediaMs) - 40;
      }

      final targetWallDeltaMs =
          ((relMediaMs - virtualOriginMediaMs) / speed).round();
      final elapsedWallMs = DateTime.now().millisecondsSinceEpoch - wallOriginMs;
      final sleepMs = targetWallDeltaMs - elapsedWallMs;

      if (sleepMs > 8) {
        await Future<void>.delayed(
          Duration(milliseconds: sleepMs < 40 ? sleepMs : 40),
        );
        continue;
      }

      frameQueue.removeFirst();
      final rawRtpMs = rtpClockBaseMs +
          ((relMediaMs - virtualOriginMediaMs) / speed).round();
      final rtpMs = rawRtpMs <= lastRtpMs ? lastRtpMs + 1 : rawRtpMs;

      lastRelMediaMs = relMediaMs;
      lastRtpMs = rtpMs;

      if (next.isVideo) {
        lastCurrentTimestampMs = next.timestampMs;
        rtspServer.pushVideo(
          FrameData(
            rawType: next.isKeyframe ? 0x00 : 0x01,
            frameId: next.frameId,
            frameType: next.mediaType,
            frameRate: 25,
            timestamp: rtpMs,
            codec: next.codec,
            payload: next.payload,
          ),
        );
      } else if (next.isAudio && (speed - 1.0).abs() < 0.01) {
        rtspServer.pushAudio(
          FrameData(
            rawType: 0x16,
            frameId: next.frameId,
            frameType: 0x16,
            frameRate: 0,
            timestamp: rtpMs,
            codec: VideoCodec.unknown,
            payload: next.payload,
          ),
        );
      }

      maybeSendAck();

      final now = DateTime.now();
      if (now.difference(lastProgressEmit).inMilliseconds >= 250) {
        lastProgressEmit = now;
        emitStatus(
          phase: PlaybackPhase.playing,
          message: 'Memutar rekaman',
          rtspUrl: rtspServer.rtspUrl,
        );
      }
    }
  } catch (e) {
    if (!stopped) {
      emitStatus(
        phase: PlaybackPhase.error,
        message: 'Kesalahan pemutaran rekaman: $e',
      );
    }
  } finally {
    final s = sock;
    if (s != null) {
      try {
        s.add(V380PlaybackClient.buildPlaybackStopPacket());
        await s.flush();
      } catch (_) {}
    }
    await reader?.dispose();
    try {
      s?.destroy();
    } catch (_) {}
    await rtspServer.dispose();
    cmdPort.close();
  }
}

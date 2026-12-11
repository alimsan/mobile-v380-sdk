import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../config/env_config.dart';
import '../icam365/icam365_cloud_client.dart';
import '../icam365/icam365_models.dart';
import '../icam365/icam365_session_storage.dart';
import '../icam365/icam365_stream_isolate.dart';
import '../models/camera_config.dart';
import '../models/stream_status.dart';
import '../protocol/camera_stream_isolate.dart';
import '../protocol/v380_commands.dart';
import '../protocol/v380_stream_isolate.dart';
import '../services/camera_storage_service.dart';
import '../services/snapshot_service.dart';
import '../services/thumbnail_frame_validator.dart';

class CameraStreamController extends ChangeNotifier {
  CameraConfig _config;
  final SnapshotService _snapshotService = SnapshotService();
  final Player player;
  late final VideoController videoController;

  CameraStreamIsolate? _isolate;
  StreamSubscription<StreamStatus>? _statusSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<VideoParams>? _videoParamsSub;

  StreamStatus _status = const StreamStatus();
  bool _muted = true;
  bool _tempMuted = false;
  bool _videoRendered = false;
  bool _probingFirstFrame = false;
  int _renderProbeToken = 0;
  String? _openedRtspUrl;
  bool _configured = false;
  bool _disposed = false;
  bool _retriedIcamAuth = false;
  Uint8List? _firstRenderedJpeg;
  Timer? _renderWatchdog;
  Future<void> _playerOp = Future<void>.value();

  CameraStreamController(
    this._config, {
    int? videoWidth,
    int? videoHeight,
    bool autoMuted = true,
  })  : _muted = autoMuted,
        player = Player(
          configuration: const PlayerConfiguration(
            bufferSize: 2 * 1024 * 1024,
            logLevel: MPVLogLevel.warn,
          ),
        ) {
    videoController = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: false,
        width: videoWidth,
        height: videoHeight,
      ),
    );
    _listenPlayerEvents();
  }

  CameraConfig get config => _config;
  StreamStatus get status => _status;
  bool get isMuted => _muted;
  bool get isHd => _config.hdQuality;
  bool get isVideoRendered => _videoRendered;
  Uint8List? get firstRenderedJpeg => _firstRenderedJpeg;

  double get _effectiveVolume => (_muted || _tempMuted) ? 0.0 : 100.0;

  Future<void> _enqueuePlayerOp(Future<void> Function() action) {
    _playerOp = _playerOp.then((_) async {
      if (_disposed) return;
      try {
        await action();
      } catch (e) {
        debugPrint('[MPV][${_config.name}] op error: $e');
      }
    });
    return _playerOp;
  }

  Future<void> _configureLowLatency() async {
    if (_configured) return;
    _configured = true;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('profile', 'low-latency');
      await platform.setProperty('vd-lavc-show-all', 'no');
      await platform.setProperty('vd-lavc-threads', '2');
      await platform.setProperty('cache', 'no');
      await platform.setProperty('untimed', 'yes');
      await platform.setProperty('demuxer-lavf-o', 'rtsp_transport=tcp');
      await platform.setProperty('demuxer-lavf-probesize', '98304');
      await platform.setProperty('demuxer-lavf-analyzeduration', '0.3');
      await platform.setProperty('framedrop', 'vo');
    }
    await player.setVolume(_effectiveVolume);
  }

  void _startRenderWatchdog(String expectedUrl) {
    _renderWatchdog?.cancel();
    _renderWatchdog = Timer(const Duration(seconds: 15), () {
      if (_disposed) return;
      if (!_videoRendered &&
          _openedRtspUrl == expectedUrl &&
          _status.phase == StreamPhase.streaming) {
        debugPrint('[V380][${_config.name}] render watchdog timeout -> reconnect');
        reconnect();
      }
    });
  }

  Future<void> _waitForFirstRenderedFrame(String? expectedUrl) async {
    if (_disposed || _videoRendered || _probingFirstFrame) return;
    final token = ++_renderProbeToken;
    _probingFirstFrame = true;

    bool isStale() =>
        _disposed ||
        _videoRendered ||
        token != _renderProbeToken ||
        (expectedUrl != null && _openedRtspUrl != expectedUrl);

    try {
      final platform = player.platform;
      if (platform is! NativePlayer) {
        _videoRendered = true;
        _renderWatchdog?.cancel();
        notifyListeners();
        return;
      }

      int voReadyTicks = 0;
      int nonGreyUniformTicks = 0;
      int screenshotNullTicks = 0;
      bool requestedFreshIdr = false;

      for (int attempt = 0; attempt < 65; attempt++) {
        if (isStale()) return;

        final rect = videoController.rect.value;
        final surfaceReady = rect != null && rect.width > 1.0 && rect.height > 1.0;

        String currentVo = '';
        String voConfigured = '';
        try {
          currentVo = (await platform.getProperty(
            'current-vo',
            waitForInitialization: false,
          ))
              .trim();
          voConfigured = (await platform.getProperty(
            'vo-configured',
            waitForInitialization: false,
          ))
              .trim();
        } catch (_) {}

        final voAttached =
            surfaceReady && currentVo.isNotEmpty && currentVo != 'null';
        final voReady = voAttached && voConfigured == 'yes';

        if (!voReady) {
          voReadyTicks = 0;
          await Future<void>.delayed(const Duration(milliseconds: 120));
          continue;
        }

        voReadyTicks++;

        Uint8List? jpeg;
        try {
          jpeg = await player
              .screenshot(format: 'image/jpeg')
              .timeout(
                const Duration(milliseconds: 1800),
                onTimeout: () => null,
              );
        } catch (_) {
          jpeg = null;
        }
        if (isStale()) return;

        final visualStatus = await ThumbnailFrameValidator.classifyJpeg(jpeg);
        if (isStale()) return;

        if (visualStatus == FrameVisualStatus.validDetail) {
          _firstRenderedJpeg = jpeg;
          _videoRendered = true;
          _renderWatchdog?.cancel();
          debugPrint(
            '[MPV][${_config.name}] first verified frame ready (vo=$currentVo, keySeq=${_status.keyframeSeq}, bytes=${jpeg?.length ?? 0})',
          );
          notifyListeners();
          return;
        }

        if (visualStatus == FrameVisualStatus.flatGrey) {
          nonGreyUniformTicks = 0;
          screenshotNullTicks = 0;
          if (!requestedFreshIdr &&
              voReadyTicks >= 3 &&
              !_config.useCustomRtsp) {
            requestedFreshIdr = true;
            _isolate?.gateForFreshKeyframe();
          }
        } else if (visualStatus == FrameVisualStatus.flatDarkOrUniform) {
          nonGreyUniformTicks++;
          screenshotNullTicks = 0;
          if (nonGreyUniformTicks >= 4) {
            _videoRendered = true;
            _renderWatchdog?.cancel();
            debugPrint(
              '[MPV][${_config.name}] uniform non-grey fallback ready (vo=$currentVo, keySeq=${_status.keyframeSeq})',
            );
            notifyListeners();
            return;
          }
        } else {
          screenshotNullTicks++;
          if (voReadyTicks >= 2 && screenshotNullTicks >= 2) {
            _videoRendered = true;
            _renderWatchdog?.cancel();
            debugPrint(
              '[MPV][${_config.name}] headless vo fallback ready (vo=$currentVo, keySeq=${_status.keyframeSeq})',
            );
            notifyListeners();
            return;
          }
        }

        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } finally {
      if (token == _renderProbeToken) {
        _probingFirstFrame = false;
      }
    }
  }

  void _listenPlayerEvents() {
    _errorSub = player.stream.error.listen((err) {
      if (_disposed || err.isEmpty) return;
      debugPrint('[MPV][${_config.name}] $err');
      if (_config.useCustomRtsp) {
        _status = _status.copyWith(
          phase: StreamPhase.error,
          message: 'RTSP error: $err',
        );
        notifyListeners();
      } else if (_status.phase == StreamPhase.streaming &&
          (err.contains('Could not open') || err.contains('Failed to open'))) {
        Future<void>.delayed(const Duration(seconds: 1), () {
          if (!_disposed) reconnect();
        });
      }
    });

    _playingSub = player.stream.playing.listen((isPlaying) {
      if (_disposed) return;
      if (isPlaying && _config.useCustomRtsp) {
        _status = _status.copyWith(
          phase: StreamPhase.streaming,
          message: 'Live RTSP',
        );
        notifyListeners();
      }
    });

    _completedSub = player.stream.completed.listen((completed) {
      if (_disposed || !completed) return;
      if (_status.phase == StreamPhase.streaming) {
        debugPrint('[MPV][${_config.name}] stream EOF -> reconnect');
        Future<void>.delayed(const Duration(seconds: 1), () {
          if (!_disposed) reconnect();
        });
      }
    });

    _videoParamsSub = player.stream.videoParams.listen((p) {
      if (_disposed) return;
      final w = p.dw ?? 0;
      final h = p.dh ?? 0;
      if (w > 0 && h > 0) {
        debugPrint('[MPV][${_config.name}] video: ${w}x$h');
        if (!_videoRendered && !_probingFirstFrame) {
          _waitForFirstRenderedFrame(_openedRtspUrl);
        }
      }
    });
  }

  Future<bool> _refreshIcamCredentialsIfNeeded({
    bool forceRelogin = false,
  }) async {
    if (!_config.isIcam365 || _config.cloudDeviceId.trim().isEmpty) {
      return false;
    }
    try {
      final storage = Icam365SessionStorage();
      final env = EnvConfig.icam365Config();
      Icam365CloudSession? session = await storage.loadSession();
      if (session == null && env.hasToken) {
        session = Icam365CloudSession(
          email: env.email,
          token: env.token,
          accountPassword: env.password,
          apiBaseUrl: env.apiBaseUrl,
          openApiBaseUrl: env.openApiBaseUrl,
        );
      }

      final client = Icam365CloudClient(
        apiBaseUrl: session?.apiBaseUrl ?? env.apiBaseUrl,
        openApiBaseUrl: session?.openApiBaseUrl ?? env.openApiBaseUrl,
        timeout: const Duration(milliseconds: 2200),
      );
      final refreshed = await client
          .refreshDeviceCredentials(
            deviceUuid: _config.cloudDeviceId,
            currentSession: session,
            fallbackEmail: env.email,
            fallbackPassword: env.password,
            forceRelogin: forceRelogin,
          )
          .timeout(const Duration(milliseconds: 2500));

      if (refreshed == null) return false;
      if (refreshed.session != null) {
        await storage.saveSession(refreshed.session!);
      }

      final nextPwd = refreshed.password.isNotEmpty
          ? refreshed.password
          : _config.password;
      final nextSig = refreshed.tgwebrtc2.isNotEmpty
          ? refreshed.tgwebrtc2
          : _config.cloudSignalConfig;
      final changed = nextPwd != _config.password ||
          nextSig != _config.cloudSignalConfig;
      if (changed) {
        _config = _config.copyWith(
          password: nextPwd,
          cloudSignalConfig: nextSig,
        );
        final camStorage = CameraStorageService();
        final allCams = await camStorage.loadCameras();
        final idx = allCams.indexWhere(
          (c) =>
              c.id == _config.id ||
              (c.isIcam365 && c.cloudDeviceId == _config.cloudDeviceId),
        );
        if (idx >= 0) {
          allCams[idx] = allCams[idx].copyWith(
            password: nextPwd,
            cloudSignalConfig: nextSig,
          );
          await camStorage.saveCameras(allCams);
        }
        if (!_disposed) notifyListeners();
      }
      return changed || refreshed.session != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> start({bool resetAuthRetry = true}) async {
    if (_disposed) return;
    if (resetAuthRetry) _retriedIcamAuth = false;
    await stop();
    _openedRtspUrl = null;
    _videoRendered = false;
    _firstRenderedJpeg = null;
    _renderProbeToken++;
    _probingFirstFrame = false;

    await _enqueuePlayerOp(_configureLowLatency);
    if (_disposed) return;

    if (_config.useCustomRtsp && _config.customRtspUrl.trim().isNotEmpty) {
      final url = _config.customRtspUrl.trim();
      _openedRtspUrl = url;
      _status = StreamStatus(
        phase: StreamPhase.connecting,
        message: 'Menyambung ke RTSP...',
        rtspUrl: url,
      );
      notifyListeners();
      _startRenderWatchdog(url);
      await _enqueuePlayerOp(() async {
        await player.open(Media(url), play: true);
        await player.setVolume(_effectiveVolume);
        if (!_disposed &&
            _openedRtspUrl == url &&
            !_videoRendered &&
            !_probingFirstFrame) {
          unawaited(_waitForFirstRenderedFrame(url));
        }
      });
      return;
    }

    _status = const StreamStatus(
      phase: StreamPhase.authenticating,
      message: 'Menghubungkan ke kamera...',
    );
    notifyListeners();

    if (_config.isIcam365) {
      await _refreshIcamCredentialsIfNeeded();
      if (_disposed) return;
    }

    final CameraStreamIsolate isolate = _config.isIcam365
        ? Icam365StreamIsolate()
        : V380StreamIsolate();
    _isolate = isolate;
    _statusSub = isolate.statusStream.listen((nextStatus) {
      if (_disposed) return;
      if (_status.phase != nextStatus.phase) {
        debugPrint(
          '[V380][${_config.name}] ${nextStatus.phase.name}: ${nextStatus.message} (${nextStatus.rtspUrl ?? ''})',
        );
      }
      if (nextStatus.phase == StreamPhase.authError &&
          _config.isIcam365 &&
          !_retriedIcamAuth) {
        _retriedIcamAuth = true;
        _status = const StreamStatus(
          phase: StreamPhase.authenticating,
          message: 'Menyegarkan kredensial iCam365...',
        );
        notifyListeners();
        () async {
          final updated = await _refreshIcamCredentialsIfNeeded(
            forceRelogin: true,
          );
          if (_disposed) return;
          if (updated) {
            await start(resetAuthRetry: false);
          } else {
            _status = nextStatus;
            notifyListeners();
          }
        }();
        return;
      }
      _status = nextStatus;

      if (nextStatus.phase == StreamPhase.streaming &&
          nextStatus.rtspUrl != null &&
          nextStatus.rtspUrl != _openedRtspUrl) {
        final url = nextStatus.rtspUrl!;
        _openedRtspUrl = url;
        _videoRendered = false;
        _firstRenderedJpeg = null;
        _startRenderWatchdog(url);
        notifyListeners();
        _enqueuePlayerOp(() async {
          await player.stop();
          await _configureLowLatency();
          if (_disposed || _openedRtspUrl != url) return;
          await player.open(Media(url), play: true);
          await player.setVolume(_effectiveVolume);
          if (!_disposed &&
              _openedRtspUrl == url &&
              !_videoRendered &&
              !_probingFirstFrame) {
            unawaited(_waitForFirstRenderedFrame(url));
          }
        });
      } else if (nextStatus.phase == StreamPhase.reconnecting ||
          nextStatus.phase == StreamPhase.authenticating) {
        final hadOpened = _openedRtspUrl != null;
        _openedRtspUrl = null;
        _videoRendered = false;
        _firstRenderedJpeg = null;
        _renderProbeToken++;
        _probingFirstFrame = false;
        _renderWatchdog?.cancel();
        notifyListeners();
        if (hadOpened) {
          _enqueuePlayerOp(() async {
            await player.stop();
          });
        }
      } else {
        notifyListeners();
      }
    });

    await isolate.start(_config);
  }

  Future<void> updateConfig(CameraConfig updated) async {
    final needsRestart = _config.ip != updated.ip ||
        _config.port != updated.port ||
        _config.deviceId != updated.deviceId ||
        _config.username != updated.username ||
        _config.password != updated.password ||
        _config.hdQuality != updated.hdQuality ||
        _config.useCustomRtsp != updated.useCustomRtsp ||
        _config.customRtspUrl != updated.customRtspUrl ||
        _config.connectionMode != updated.connectionMode ||
        _config.provider != updated.provider ||
        _config.cloudDeviceId != updated.cloudDeviceId ||
        _config.cloudSignalConfig != updated.cloudSignalConfig;
    _config = updated;
    notifyListeners();
    if (needsRestart) {
      await start();
    }
  }

  Future<void> reconnect() => start();

  Future<void> toggleMute() async {
    _muted = !_muted;
    await player.setVolume(_effectiveVolume);
    notifyListeners();
  }

  Future<void> setTemporaryMute(bool muted) async {
    if (_tempMuted == muted) return;
    _tempMuted = muted;
    await player.setVolume(_effectiveVolume);
    notifyListeners();
  }

  Future<void> toggleQuality() async {
    _config = _config.copyWith(hdQuality: !_config.hdQuality);
    if (!_config.isIcam365) {
      await start();
      return;
    }
    _openedRtspUrl = null;
    _videoRendered = false;
    _firstRenderedJpeg = null;
    _renderProbeToken++;
    _probingFirstFrame = false;
    _renderWatchdog?.cancel();
    _status = _status.copyWith(
      phase: StreamPhase.buffering,
      message: _config.hdQuality ? 'Beralih ke HD...' : 'Beralih ke SD...',
    );
    notifyListeners();
    await _enqueuePlayerOp(() async {
      await player.stop();
    });
    _isolate?.setQuality(_config.hdQuality);
  }

  void sendControl(V380ControlCommand command) {
    _isolate?.sendControl(command);
  }

  Future<Uint8List?> captureJpegBytes() async {
    if (_disposed) return null;
    try {
      final bytes = await player
          .screenshot(format: 'image/jpeg')
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (bytes == null || bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<String?> takeSnapshot() async {
    final png = await player.screenshot(format: 'image/png');
    if (png == null || png.isEmpty) return null;
    return _snapshotService.savePng(_config.name, png);
  }

  Future<void> stop() async {
    _renderWatchdog?.cancel();
    _renderWatchdog = null;
    _renderProbeToken++;
    _probingFirstFrame = false;
    _openedRtspUrl = null;
    _videoRendered = false;
    _firstRenderedJpeg = null;
    await _statusSub?.cancel();
    _statusSub = null;
    await _isolate?.dispose();
    _isolate = null;
    await _enqueuePlayerOp(() async {
      await player.stop();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _renderWatchdog?.cancel();
    _renderWatchdog = null;
    _renderProbeToken++;
    _probingFirstFrame = false;
    _statusSub?.cancel();
    _errorSub?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _videoParamsSub?.cancel();
    _isolate?.dispose();
    player.dispose();
    super.dispose();
  }
}

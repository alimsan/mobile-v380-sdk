import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/camera_config.dart';
import '../models/recording_item.dart';
import '../protocol/v380_playback_client.dart';
import '../protocol/v380_playback_isolate.dart';
import '../services/snapshot_service.dart';

enum RecordingFilter { all, alarmOnly }

typedef RecordingsFetcher = Future<
    ({
      List<RecordingItem> items,
      V380PlaybackEndpoint? endpoint,
      String? error,
      bool isAuthError,
    })> Function(
  CameraConfig config,
  DateTime date, {
  V380PlaybackEndpoint? cachedEndpoint,
});

typedef SdInfoFetcher = Future<
    ({
      SdCardInfo? info,
      V380PlaybackEndpoint? endpoint,
      String? error,
    })> Function(
  CameraConfig config, {
  V380PlaybackEndpoint? cachedEndpoint,
});

typedef SdFormatter = Future<({bool success, String message})> Function(
  CameraConfig config, {
  V380PlaybackEndpoint? cachedEndpoint,
});

class PlaybackController extends ChangeNotifier {
  final CameraConfig camera;
  final RecordingsFetcher _fetchRecordings;
  final SdInfoFetcher _fetchSdInfo;
  final SdFormatter _formatSd;
  final SnapshotService _snapshotService = SnapshotService();

  final Player? player;
  late final VideoController? videoController;

  V380PlaybackIsolate? _isolate;
  V380PlaybackEndpoint? _cachedEndpoint;
  StreamSubscription<PlaybackStatus>? _statusSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<VideoParams>? _videoParamsSub;

  DateTime _selectedDate;
  RecordingFilter _filter = RecordingFilter.all;
  List<RecordingItem> _allRecordings = const [];
  RecordingItem? _activeRecording;
  SdCardInfo? _sdCardInfo;

  bool _loadingRecordings = false;
  bool _loadingSdInfo = false;
  bool _formattingSd = false;
  bool _muted = false;
  bool _videoRendered = false;
  bool _configured = false;
  bool _disposed = false;
  double _speed = 1.0;
  int _seekBaseOffsetSec = 0;
  int _currentOffsetSec = 0;
  String? _listError;
  String? _sdError;
  String? _openedRtspUrl;
  PlaybackStatus _status = const PlaybackStatus();
  Future<void> _playerOp = Future<void>.value();

  PlaybackController(
    this.camera, {
    DateTime? initialDate,
    bool initializePlayer = true,
    RecordingsFetcher? recordingsFetcher,
    SdInfoFetcher? sdInfoFetcher,
    SdFormatter? sdFormatter,
  })  : _selectedDate = _dateOnly(initialDate ?? DateTime.now()),
        _fetchRecordings =
            recordingsFetcher ?? V380PlaybackClient.fetchRecordings,
        _fetchSdInfo = sdInfoFetcher ?? V380PlaybackClient.fetchSdCardInfo,
        _formatSd = sdFormatter ?? V380PlaybackClient.formatSdCard,
        player = initializePlayer
            ? Player(
                configuration: const PlayerConfiguration(
                  bufferSize: 2 * 1024 * 1024,
                  logLevel: MPVLogLevel.warn,
                ),
              )
            : null {
    if (player != null) {
      videoController = VideoController(
        player!,
        configuration: const VideoControllerConfiguration(
          enableHardwareAcceleration: false,
        ),
      );
      _listenPlayerEvents();
    } else {
      videoController = null;
    }
  }

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  DateTime get selectedDate => _selectedDate;
  RecordingFilter get filter => _filter;
  List<RecordingItem> get allRecordings => _allRecordings;
  List<RecordingItem> get filteredRecordings {
    if (_filter == RecordingFilter.alarmOnly) {
      return _allRecordings.where((r) => r.isAlarm).toList(growable: false);
    }
    return _allRecordings;
  }

  RecordingItem? get activeRecording => _activeRecording;
  SdCardInfo? get sdCardInfo => _sdCardInfo;
  bool get isLoadingRecordings => _loadingRecordings;
  bool get isLoadingSdInfo => _loadingSdInfo;
  bool get isFormattingSd => _formattingSd;
  bool get isMuted => _muted;
  bool get isVideoRendered => _videoRendered;
  bool get isPaused => _status.isPaused;
  double get speed => _speed;
  int get currentOffsetSec => _currentOffsetSec;
  String? get listError => _listError;
  String? get sdError => _sdError;
  PlaybackStatus get status => _status;

  int get activeIndex {
    final active = _activeRecording;
    if (active == null) return -1;
    return filteredRecordings.indexWhere((r) => r == active);
  }

  bool get hasPrevious => activeIndex > 0;
  bool get hasNext {
    final idx = activeIndex;
    return idx >= 0 && idx + 1 < filteredRecordings.length;
  }

  Future<void> _enqueuePlayerOp(Future<void> Function() action) {
    _playerOp = _playerOp.then((_) async {
      if (_disposed) return;
      try {
        await action();
      } catch (e) {
        debugPrint('[MPV-PB][${camera.name}] op error: $e');
      }
    });
    return _playerOp;
  }

  Future<void> _configurePlayer() async {
    final p = player;
    if (p == null || _configured) return;
    _configured = true;
    final platform = p.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('profile', 'low-latency');
      await platform.setProperty('vd-lavc-show-all', 'no');
      await platform.setProperty('cache', 'no');
      await platform.setProperty('untimed', 'yes');
      await platform.setProperty('demuxer-lavf-o', 'rtsp_transport=tcp');
      await platform.setProperty('demuxer-lavf-probesize', '131072');
      await platform.setProperty('demuxer-lavf-analyzeduration', '0.5');
    }
    await p.setVolume(_muted ? 0.0 : 100.0);
  }

  void _listenPlayerEvents() {
    final p = player;
    if (p == null) return;

    _errorSub = p.stream.error.listen((err) {
      if (_disposed || err.isEmpty) return;
      debugPrint('[MPV-PB][${camera.name}] $err');
    });

    _videoParamsSub = p.stream.videoParams.listen((vp) {
      if (_disposed) return;
      if ((vp.dw ?? 0) > 0 && (vp.dh ?? 0) > 0 && !_videoRendered) {
        _videoRendered = true;
        notifyListeners();
      }
    });
  }

  Future<void> init({bool autoPlayLatest = true}) async {
    await loadRecordings(_selectedDate, autoPlayLatest: autoPlayLatest);
    unawaited(loadSdCardInfo());
  }

  Future<void> loadRecordings(
    DateTime date, {
    bool autoPlayLatest = true,
  }) async {
    _selectedDate = _dateOnly(date);
    _loadingRecordings = true;
    _listError = null;
    notifyListeners();

    final res = await _fetchRecordings(
      camera,
      _selectedDate,
      cachedEndpoint: _cachedEndpoint,
    );
    if (_disposed) return;

    if (res.endpoint != null) {
      _cachedEndpoint = res.endpoint;
    }
    _allRecordings = res.items;
    _listError = res.error;
    _loadingRecordings = false;
    notifyListeners();

    if (autoPlayLatest && filteredRecordings.isNotEmpty) {
      await playRecording(filteredRecordings.last);
    }
  }

  Future<void> loadSdCardInfo() async {
    _loadingSdInfo = true;
    _sdError = null;
    notifyListeners();

    final res = await _fetchSdInfo(
      camera,
      cachedEndpoint: _cachedEndpoint,
    );
    if (_disposed) return;

    if (res.endpoint != null) {
      _cachedEndpoint = res.endpoint;
    }
    _sdCardInfo = res.info;
    _sdError = res.error;
    _loadingSdInfo = false;
    notifyListeners();
  }

  Future<({bool success, String message})> formatSdCard() async {
    if (_formattingSd) {
      return (success: false, message: 'Proses format sedang berlangsung.');
    }
    _formattingSd = true;
    notifyListeners();

    await stopPlayback();
    final res = await _formatSd(camera, cachedEndpoint: _cachedEndpoint);
    if (_disposed) return res;

    _formattingSd = false;
    if (res.success) {
      _allRecordings = const [];
      _activeRecording = null;
      _currentOffsetSec = 0;
      _status = const PlaybackStatus();
    }
    notifyListeners();

    if (res.success) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!_disposed) {
        await loadSdCardInfo();
        await loadRecordings(_selectedDate, autoPlayLatest: false);
      }
    }
    return res;
  }

  void setFilter(RecordingFilter next) {
    if (_filter == next) return;
    _filter = next;
    notifyListeners();
  }

  Future<void> playRecording(
    RecordingItem item, {
    Duration seekOffset = Duration.zero,
  }) async {
    if (_disposed) return;
    await stopPlayback();
    if (_disposed) return;

    final maxSec = item.duration.inSeconds;
    final clampedOffsetSec =
        seekOffset.inSeconds.clamp(0, maxSec > 1 ? maxSec - 1 : 0);
    final seekTarget = item.startTime.add(Duration(seconds: clampedOffsetSec));

    _activeRecording = item;
    _seekBaseOffsetSec = clampedOffsetSec;
    _currentOffsetSec = clampedOffsetSec;
    _videoRendered = false;
    _openedRtspUrl = null;
    _status = PlaybackStatus(
      phase: PlaybackPhase.opening,
      message: 'Membuka rekaman ${item.timeRangeLabel}...',
      speed: _speed,
    );
    notifyListeners();

    await _enqueuePlayerOp(_configurePlayer);
    if (_disposed) return;

    final isolate = V380PlaybackIsolate();
    _isolate = isolate;
    _statusSub = isolate.statusStream.listen((nextStatus) {
      if (_disposed) return;
      _status = nextStatus;

      if (nextStatus.currentTimestampMs > 0) {
        final utc = DateTime.fromMillisecondsSinceEpoch(
          nextStatus.currentTimestampMs,
          isUtc: true,
        );
        final wallClock = DateTime(
          utc.year,
          utc.month,
          utc.day,
          utc.hour,
          utc.minute,
          utc.second,
        );
        final diffSec = wallClock.difference(item.startTime).inSeconds;
        final upper = item.duration.inSeconds;
        _currentOffsetSec = upper > 0
            ? diffSec.clamp(0, upper)
            : (diffSec < 0 ? 0 : diffSec);
      }

      if ((nextStatus.phase == PlaybackPhase.buffering ||
              nextStatus.phase == PlaybackPhase.playing) &&
          nextStatus.rtspUrl != null &&
          nextStatus.rtspUrl != _openedRtspUrl) {
        final url = nextStatus.rtspUrl!;
        _openedRtspUrl = url;
        _enqueuePlayerOp(() async {
          await player?.stop();
          await _configurePlayer();
          if (_disposed || _openedRtspUrl != url) return;
          await player?.open(Media(url), play: true);
          await player?.setVolume(_muted ? 0.0 : 100.0);
        });
      } else if (nextStatus.phase == PlaybackPhase.playing &&
          !_videoRendered &&
          player == null) {
        _videoRendered = true;
      }

      if (nextStatus.phase == PlaybackPhase.completed) {
        _currentOffsetSec = item.duration.inSeconds;
        notifyListeners();
        if (hasNext) {
          unawaited(playNext());
        }
        return;
      }

      notifyListeners();
    });

    await isolate.start(
      camera,
      item,
      seekTime: seekTarget,
      speed: _speed,
      endpoint: _cachedEndpoint,
    );
  }

  Future<void> seekToOffset(Duration offset) async {
    final active = _activeRecording;
    if (active == null) return;
    await playRecording(active, seekOffset: offset);
  }

  Future<void> seekRelative(int deltaSeconds) async {
    final active = _activeRecording;
    if (active == null) return;
    final target = _currentOffsetSec + deltaSeconds;
    await seekToOffset(Duration(seconds: target));
  }

  Future<void> togglePause() async {
    if (_activeRecording == null) return;
    if (_status.isPaused) {
      _isolate?.resume();
      await _enqueuePlayerOp(() async {
        await player?.play();
      });
    } else {
      _isolate?.pause();
      await _enqueuePlayerOp(() async {
        await player?.pause();
      });
    }
  }

  Future<void> cycleSpeed() async {
    final next = switch (_speed) {
      < 0.9 => 1.0,
      < 1.5 => 2.0,
      _ => 0.5,
    };
    _speed = next;
    _isolate?.setSpeed(next);
    notifyListeners();
  }

  Future<void> toggleMute() async {
    _muted = !_muted;
    await player?.setVolume(_muted ? 0.0 : 100.0);
    notifyListeners();
  }

  Future<void> playPrevious() async {
    final idx = activeIndex;
    if (idx > 0) {
      await playRecording(filteredRecordings[idx - 1]);
    }
  }

  Future<void> playNext() async {
    final idx = activeIndex;
    if (idx >= 0 && idx + 1 < filteredRecordings.length) {
      await playRecording(filteredRecordings[idx + 1]);
    }
  }

  Future<String?> takeSnapshot() async {
    final p = player;
    if (p == null) return null;
    final png = await p.screenshot(format: 'image/png');
    if (png == null || png.isEmpty) return null;
    return _snapshotService.savePng('${camera.name}_playback', png);
  }

  Future<void> stopPlayback() async {
    _openedRtspUrl = null;
    _videoRendered = false;
    await _statusSub?.cancel();
    _statusSub = null;
    await _isolate?.dispose();
    _isolate = null;
    await _enqueuePlayerOp(() async {
      await player?.stop();
    });
  }

  int get seekBaseOffsetSec => _seekBaseOffsetSec;

  @override
  void dispose() {
    _disposed = true;
    _statusSub?.cancel();
    _errorSub?.cancel();
    _videoParamsSub?.cancel();
    _isolate?.dispose();
    player?.dispose();
    super.dispose();
  }
}

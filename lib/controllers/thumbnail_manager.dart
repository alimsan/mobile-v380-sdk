import 'dart:async';
import 'package:flutter/foundation.dart';
import '../icam365/icam365_cloud_client.dart';
import '../models/camera_config.dart';
import '../models/stream_status.dart';
import '../services/thumbnail_frame_validator.dart';
import '../services/thumbnail_service.dart';
import 'camera_stream_controller.dart';

class CameraThumbnailState {
  final ThumbnailInfo info;
  final bool isCapturing;
  final bool isAuthError;
  final String? errorMessage;

  const CameraThumbnailState({
    required this.info,
    this.isCapturing = false,
    this.isAuthError = false,
    this.errorMessage,
  });

  CameraThumbnailState copyWith({
    ThumbnailInfo? info,
    bool? isCapturing,
    bool? isAuthError,
    String? errorMessage,
    bool clearError = false,
  }) {
    return CameraThumbnailState(
      info: info ?? this.info,
      isCapturing: isCapturing ?? this.isCapturing,
      isAuthError: isAuthError ?? this.isAuthError,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ThumbnailManager extends ChangeNotifier {
  static const Duration _maxConnectWait = Duration(seconds: 16);

  final ThumbnailService _service;
  final Map<String, CameraThumbnailState> _states = {};
  final List<CameraConfig> _queue = [];
  final Set<String> _forceLiveIds = <String>{};

  bool _processing = false;
  bool _paused = false;
  bool _disposed = false;
  CameraStreamController? _activeCtrl;
  String? _activeCameraId;

  ThumbnailManager({ThumbnailService? service})
      : _service = service ?? ThumbnailService();

  CameraThumbnailState stateFor(String cameraId) {
    return _states[cameraId] ??
        CameraThumbnailState(info: ThumbnailInfo(cameraId: cameraId));
  }

  Future<void> checkAndRefresh(
    List<CameraConfig> cameras, {
    bool forceAll = false,
  }) async {
    if (_disposed) return;

    final activeIds = cameras.map((c) => c.id).toSet();
    _states.removeWhere((id, _) => !activeIds.contains(id));

    final toRefresh = <CameraConfig>[];
    for (final cam in cameras) {
      final prev = _states[cam.id];
      final info = await _service.loadThumbnail(
        cam.id,
        revision: prev?.info.revision ?? 0,
      );
      if (_disposed) return;

      _states[cam.id] = CameraThumbnailState(
        info: info,
        isCapturing: prev?.isCapturing ?? false,
        isAuthError: false,
        errorMessage: null,
      );

      if (forceAll || !info.exists || info.isExpired()) {
        if (forceAll) {
          _forceLiveIds.add(cam.id);
        }
        toRefresh.add(cam);
      }
    }

    notifyListeners();

    for (final cam in toRefresh) {
      _enqueue(cam);
    }
    _startProcessingIfNeeded();
  }

  Future<void> refreshSingle(CameraConfig camera) async {
    if (_disposed) return;
    final prev = _states[camera.id];
    final info = await _service.loadThumbnail(
      camera.id,
      revision: prev?.info.revision ?? 0,
    );
    if (_disposed) return;
    _states[camera.id] = CameraThumbnailState(
      info: info,
      isCapturing: prev?.isCapturing ?? false,
    );
    _forceLiveIds.add(camera.id);
    _enqueue(camera);
    notifyListeners();
    _startProcessingIfNeeded();
  }

  Future<void> saveExternalThumbnail(
    String cameraId,
    Uint8List jpegBytes,
  ) async {
    if (_disposed || jpegBytes.isEmpty) return;
    if (!await ThumbnailFrameValidator.isValidJpeg(jpegBytes)) return;
    if (_disposed) return;
    final prev = stateFor(cameraId);
    final updatedInfo = await _service.saveThumbnail(
      cameraId,
      jpegBytes,
      previousRevision: prev.info.revision,
    );
    if (_disposed) return;
    _states[cameraId] = CameraThumbnailState(
      info: updatedInfo,
      isCapturing: false,
      isAuthError: false,
    );
    notifyListeners();
  }

  Future<void> deleteCameraThumbnail(String cameraId) async {
    _queue.removeWhere((c) => c.id == cameraId);
    _forceLiveIds.remove(cameraId);
    _states.remove(cameraId);
    await _service.deleteThumbnail(cameraId);
    if (!_disposed) notifyListeners();
  }

  Future<void> pauseForLiveView() async {
    _paused = true;
    _queue.clear();
    _forceLiveIds.clear();
    final ctrl = _activeCtrl;
    final camId = _activeCameraId;
    _activeCtrl = null;
    _activeCameraId = null;
    if (ctrl != null) {
      await ctrl.stop();
      ctrl.dispose();
    }
    if (camId != null && _states.containsKey(camId)) {
      _states[camId] = _states[camId]!.copyWith(isCapturing: false);
    }
    if (!_disposed) notifyListeners();
  }

  void resumeFromLiveView(List<CameraConfig> cameras) {
    if (_disposed) return;
    _paused = false;
    checkAndRefresh(cameras);
  }

  void _enqueue(CameraConfig camera) {
    if (_activeCameraId == camera.id) return;
    final existingIdx = _queue.indexWhere((c) => c.id == camera.id);
    if (existingIdx >= 0) {
      _queue[existingIdx] = camera;
    } else {
      _queue.add(camera);
    }
  }

  void _startProcessingIfNeeded() {
    if (_processing || _paused || _disposed || _queue.isEmpty) return;
    _processQueue();
  }

  Future<void> _processQueue() async {
    if (_processing) return;
    _processing = true;
    try {
      while (!_disposed && !_paused && _queue.isNotEmpty) {
        final cam = _queue.removeAt(0);
        await _captureOne(cam);
        if (!_disposed && !_paused && _queue.isNotEmpty) {
          // Brief yield between cameras so UI frames stay smooth.
          await Future<void>.delayed(const Duration(milliseconds: 180));
        }
      }
    } finally {
      _processing = false;
    }
  }

  Future<void> _captureOne(CameraConfig camera) async {
    if (_disposed || _paused) return;

    final captureSeconds = camera.thumbnailCaptureSeconds.clamp(
      CameraConfig.minThumbnailCaptureSeconds,
      CameraConfig.maxThumbnailCaptureSeconds,
    );
    final captureWindow = Duration(seconds: captureSeconds);

    final prev = stateFor(camera.id);
    final forceLive = _forceLiveIds.remove(camera.id);
    _activeCameraId = camera.id;
    _states[camera.id] = prev.copyWith(isCapturing: true, clearError: true);
    notifyListeners();

    if (!forceLive &&
        camera.isIcam365 &&
        camera.coverImageUrl.trim().isNotEmpty &&
        !prev.info.exists) {
      final coverBytes =
          await Icam365CloudClient().downloadCoverImage(camera.coverImageUrl);
      if (_disposed) return;
      if (_paused) {
        _activeCameraId = null;
        _states[camera.id] = stateFor(camera.id).copyWith(isCapturing: false);
        notifyListeners();
        return;
      }
      if (coverBytes != null &&
          await ThumbnailFrameValidator.isValidJpeg(coverBytes)) {
        final saved = await _service.saveThumbnail(
          camera.id,
          coverBytes,
          previousRevision: prev.info.revision,
        );
        if (_disposed) return;
        _states[camera.id] = CameraThumbnailState(
          info: saved,
          isCapturing: !_paused,
          isAuthError: false,
        );
        notifyListeners();
        if (_paused) {
          _activeCameraId = null;
          return;
        }
      }
    }

    final captureConfig = camera.useCustomRtsp
        ? camera
        : camera.copyWith(hdQuality: false);

    final ctrl = CameraStreamController(
      captureConfig,
      videoWidth: 640,
      videoHeight: 360,
      autoMuted: true,
    );
    _activeCtrl = ctrl;

    bool authFailed = false;
    String? errMsg;
    Uint8List? capturedJpeg;

    final doneCompleter = Completer<void>();
    DateTime? streamStartedAt;
    Timer? overallTimer;
    Timer? windowTimer;
    bool sampling = false;

    void finish() {
      if (!doneCompleter.isCompleted) {
        doneCompleter.complete();
      }
    }

    Future<void> trySampleFrames() async {
      if (sampling || _disposed || _paused || doneCompleter.isCompleted) return;
      sampling = true;
      try {
        while (!_disposed && !_paused && !doneCompleter.isCompleted) {
          final bytes = await ctrl.captureJpegBytes();
          if (bytes != null &&
              bytes.isNotEmpty &&
              await ThumbnailFrameValidator.isValidJpeg(bytes)) {
            capturedJpeg = bytes;
            finish();
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      } finally {
        sampling = false;
      }
    }

    void onCtrlChanged() {
      if (_disposed || _paused || doneCompleter.isCompleted) {
        finish();
        return;
      }
      final st = ctrl.status;
      if (st.phase == StreamPhase.authError) {
        authFailed = true;
        errMsg = st.message;
        finish();
        return;
      }

      final firstJpeg = ctrl.firstRenderedJpeg;
      if (firstJpeg != null && firstJpeg.isNotEmpty) {
        capturedJpeg = firstJpeg;
        finish();
        return;
      }

      if (ctrl.isVideoRendered && streamStartedAt == null) {
        streamStartedAt = DateTime.now();
        windowTimer = Timer(captureWindow, finish);
      }

      if (ctrl.isVideoRendered) {
        trySampleFrames();
      }
    }

    ctrl.addListener(onCtrlChanged);
    overallTimer = Timer(_maxConnectWait + captureWindow, finish);

    try {
      await ctrl.start();
      await doneCompleter.future;
      if (capturedJpeg == null &&
          ctrl.isVideoRendered &&
          !_paused &&
          !_disposed) {
        final candidate = await ctrl
            .captureJpegBytes()
            .timeout(const Duration(milliseconds: 500), onTimeout: () => null);
        if (candidate != null &&
            await ThumbnailFrameValidator.isValidJpeg(candidate)) {
          capturedJpeg = candidate;
        }
      }
    } catch (e) {
      errMsg ??= 'Gagal mengambil thumbnail: $e';
    } finally {
      overallTimer.cancel();
      windowTimer?.cancel();
      ctrl.removeListener(onCtrlChanged);
      if (identical(_activeCtrl, ctrl)) {
        _activeCtrl = null;
        _activeCameraId = null;
      }
      await ctrl.stop();
      ctrl.dispose();
    }

    if (_disposed) return;

    if (capturedJpeg != null && capturedJpeg!.isNotEmpty) {
      final latestPrev = stateFor(camera.id);
      final saved = await _service.saveThumbnail(
        camera.id,
        capturedJpeg!,
        previousRevision: latestPrev.info.revision,
      );
      if (_disposed) return;
      _states[camera.id] = CameraThumbnailState(
        info: saved,
        isCapturing: false,
        isAuthError: false,
      );
    } else if (_paused) {
      _states[camera.id] = stateFor(camera.id).copyWith(isCapturing: false);
    } else {
      _states[camera.id] = stateFor(camera.id).copyWith(
        isCapturing: false,
        isAuthError: authFailed,
        errorMessage: errMsg ??
            (stateFor(camera.id).info.exists
                ? null
                : 'Gagal mengambil thumbnail (timeout).'),
      );
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    final ctrl = _activeCtrl;
    _activeCtrl = null;
    if (ctrl != null) {
      ctrl.stop();
      ctrl.dispose();
    }
    super.dispose();
  }
}

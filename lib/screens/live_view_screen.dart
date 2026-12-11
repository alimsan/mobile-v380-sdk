import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../controllers/camera_stream_controller.dart';
import '../controllers/talkback_controller.dart';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import '../protocol/v380_commands.dart';
import '../services/thumbnail_service.dart';
import '../widgets/live_preview_overlay.dart';
import '../widgets/ptz_control_pad.dart';
import 'playback_screen.dart';

class LiveViewScreen extends StatefulWidget {
  final CameraConfig initialCamera;
  final ThumbnailInfo? initialThumbnail;
  final Future<CameraConfig?> Function(CameraConfig current) onEditCamera;
  final Future<void> Function(Uint8List jpegBytes) onThumbnailCaptured;

  const LiveViewScreen({
    super.key,
    required this.initialCamera,
    this.initialThumbnail,
    required this.onEditCamera,
    required this.onThumbnailCaptured,
  });

  @override
  State<LiveViewScreen> createState() => _LiveViewScreenState();
}

class _LiveViewScreenState extends State<LiveViewScreen>
    with WidgetsBindingObserver {
  late CameraStreamController _controller;
  final TalkbackController _talkback = TalkbackController();
  Uint8List? _lastLiveFrameBytes;
  bool _landscapeMode = false;
  bool _takingSnapshot = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _talkback.addListener(_onTalkbackChanged);
    _controller = CameraStreamController(widget.initialCamera);
    _controller.start();
  }

  void _onTalkbackChanged() {
    if (!_talkback.isActive) {
      _controller.setTemporaryMute(false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_talkback.isActive) {
        _talkback.stop();
        _controller.setTemporaryMute(false);
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final phase = _controller.status.phase;
      if (!_controller.isVideoRendered ||
          phase == StreamPhase.reconnecting ||
          phase == StreamPhase.error) {
        _controller.reconnect();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _talkback.removeListener(_onTalkbackChanged);
    _talkback.dispose();
    _controller.dispose();
    if (_landscapeMode) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Future<void> _handleBackNavigation() async {
    if (_closing) return;
    _closing = true;
    await _talkback.stop();
    await _controller.setTemporaryMute(false);
    if (_controller.isVideoRendered) {
      try {
        final jpeg = await _controller
            .captureJpegBytes()
            .timeout(const Duration(milliseconds: 500));
        if (jpeg != null && jpeg.isNotEmpty) {
          await widget.onThumbnailCaptured(jpeg);
        }
      } catch (_) {}
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _editCamera() async {
    final updated = await widget.onEditCamera(_controller.config);
    if (updated != null && mounted) {
      await _controller.updateConfig(updated);
    }
  }

  Future<void> _openPlayback() async {
    if (_controller.config.useCustomRtsp || _controller.config.isIcam365) return;
    await _talkback.stop();
    await _controller.setTemporaryMute(false);
    await _controller.stop();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaybackScreen(camera: _controller.config),
      ),
    );
    if (mounted) {
      await _controller.start();
    }
  }

  Future<void> _toggleLandscape() async {
    setState(() => _landscapeMode = !_landscapeMode);
    if (_landscapeMode) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  Future<void> _toggleTalkback() async {
    if (_talkback.isActive) {
      await _talkback.stop();
      await _controller.setTemporaryMute(false);
      return;
    }

    await _controller.setTemporaryMute(true);
    final st = _controller.status;
    final err = await _talkback.start(
      _controller.config,
      authTicket: st.authTicket,
      sessionId: st.sessionId,
      deviceVersion: st.deviceVersion,
      useCloudRelay: st.activeRoute == ActiveRoute.cloudRelay,
      relayIp: st.activeRelayIp,
    );
    if (err != null) {
      await _controller.setTemporaryMute(false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    }
  }

  Future<void> _captureLastLiveFrame() async {
    if (!_controller.isVideoRendered) return;
    try {
      final bytes = await _controller
          .captureJpegBytes()
          .timeout(const Duration(milliseconds: 300), onTimeout: () => null);
      if (bytes != null && bytes.isNotEmpty && mounted) {
        setState(() => _lastLiveFrameBytes = bytes);
      }
    } catch (_) {}
  }

  Future<void> _handleManualReconnect() async {
    await _captureLastLiveFrame();
    if (!mounted) return;
    await _controller.reconnect();
  }

  Future<void> _handleToggleQuality() async {
    await _captureLastLiveFrame();
    if (!mounted) return;
    await _controller.toggleQuality();
  }

  Future<void> _takeSnapshot() async {
    if (_takingSnapshot) return;
    setState(() => _takingSnapshot = true);
    try {
      final path = await _controller.takeSnapshot();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            path != null
                ? 'Snapshot tersimpan: $path'
                : 'Belum ada frame video untuk disimpan.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _takingSnapshot = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, _talkback]),
        builder: (context, _) {
          final cfg = _controller.config;
          final status = _controller.status;
          final isVideoLive =
              status.phase == StreamPhase.streaming && _controller.isVideoRendered;
          final codecName = switch (status.codec) {
            VideoCodec.h265 => 'H.265',
            VideoCodec.h264 => 'H.264',
            VideoCodec.unknown => 'LIVE',
          };
          final resText = status.width > 0 && status.height > 0
              ? '${status.width}x${status.height}'
              : '';

          return Scaffold(
            backgroundColor: const Color(0xFF0D1117),
            appBar: _landscapeMode
                ? null
                : AppBar(
                    backgroundColor: const Color(0xFF161B22),
                    leading: IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: _handleBackNavigation,
                    ),
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cfg.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          [
                            status.activeRoute == ActiveRoute.cloudRelay
                                ? 'Cloud'
                                : (cfg.ip.isNotEmpty
                                    ? cfg.ip
                                    : cfg.cloudDeviceId),
                            if (resText.isNotEmpty) resText,
                            codecName,
                            if (status.fps > 0) '${status.fps} fps',
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF8B949E),
                          ),
                        ),
                      ],
                    ),
                    actions: [
                      if (!cfg.useCustomRtsp && !cfg.isIcam365)
                        IconButton(
                          tooltip: 'Rekaman SD Card',
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: const Icon(Icons.history_rounded),
                          onPressed: _openPlayback,
                        ),
                      IconButton(
                        tooltip: 'Sambung ulang',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: _handleManualReconnect,
                      ),
                      IconButton(
                        tooltip: 'Kualitas HD/SD',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        onPressed:
                            cfg.useCustomRtsp ? null : _handleToggleQuality,
                        icon: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _controller.isHd
                                ? const Color(0xFF238636)
                                : const Color(0xFF30363D),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _controller.isHd ? 'HD' : 'SD',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edit kamera',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        icon: const Icon(Icons.tune_rounded),
                        onPressed: _editCamera,
                      ),
                    ],
                  ),
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(color: Colors.black),
                        InteractiveViewer(
                          minScale: 1.0,
                          maxScale: 4.0,
                          child: Center(
                            child: Video(
                              controller: _controller.videoController,
                              controls: NoVideoControls,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        LivePreviewOverlay(
                          isVideoLive: isVideoLive,
                          status: status,
                          thumbnailPath: widget.initialThumbnail?.filePath,
                          thumbnailRevision:
                              widget.initialThumbnail?.revision ?? 0,
                          memoryPreviewBytes: _lastLiveFrameBytes,
                          onEditCamera: _editCamera,
                          onReconnect: _handleManualReconnect,
                        ),
                        if (_talkback.isTalking)
                          Positioned(
                            top: 12,
                            left: 12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDA3633)
                                    .withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.mic_rounded,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    'MIC AKTIF • BERBICARA',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else if (isVideoLive)
                          Positioned(
                            top: 12,
                            left: 12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: (status.activeRoute ==
                                              ActiveRoute.cloudRelay
                                          ? const Color(0xFF58A6FF)
                                          : const Color(0xFF3FB950))
                                      .withValues(alpha: 0.75),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 7,
                                    height: 7,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: status.activeRoute ==
                                                ActiveRoute.cloudRelay
                                            ? const Color(0xFF58A6FF)
                                            : const Color(0xFF3FB950),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    status.activeRoute == ActiveRoute.cloudRelay
                                        ? 'LIVE • CLOUD'
                                        : 'LIVE • LAN',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!cfg.useCustomRtsp && !cfg.isIcam365) ...[
                                _OverlayMicBtn(
                                  state: _talkback.state,
                                  onTap: _toggleTalkback,
                                ),
                                const SizedBox(width: 8),
                              ],
                              _OverlayCircleBtn(
                                icon: _controller.isMuted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                onTap: _controller.toggleMute,
                              ),
                              const SizedBox(width: 8),
                              _OverlayCircleBtn(
                                icon: Icons.camera_alt_rounded,
                                onTap: _takeSnapshot,
                              ),
                              const SizedBox(width: 8),
                              _OverlayCircleBtn(
                                icon: _landscapeMode
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                onTap: _toggleLandscape,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_landscapeMode && !cfg.useCustomRtsp)
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                      decoration: const BoxDecoration(
                        color: Color(0xFF161B22),
                        border: Border(
                          top: BorderSide(color: Color(0xFF30363D)),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              PtzControlPad(
                                onCommand: _controller.sendControl,
                                size: 152,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: cfg.isIcam365
                                    ? Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0D1117),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: const Color(0xFF30363D),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Row(
                                              children: [
                                                Icon(
                                                  Icons.cloud_done_outlined,
                                                  size: 16,
                                                  color: Color(0xFF58A6FF),
                                                ),
                                                SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    'iCam365 / Tange P2P',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFFE6EDF3),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              'UUID: ${cfg.cloudDeviceId.isEmpty ? '-' : cfg.cloudDeviceId}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFF8B949E),
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            const Text(
                                              'Gunakan pad PTZ di kiri untuk mengarahkan kamera via LAN atau Cloud Relay.',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFF8B949E),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          const Text(
                                            'Lampu Sorot',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF8B949E),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              _CmdChip(
                                                label: 'On',
                                                icon: Icons.lightbulb_rounded,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.lightOn,
                                                ),
                                              ),
                                              _CmdChip(
                                                label: 'Off',
                                                icon: Icons
                                                    .lightbulb_outline_rounded,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.lightOff,
                                                ),
                                              ),
                                              _CmdChip(
                                                label: 'Auto',
                                                icon: Icons.auto_mode_rounded,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.lightAuto,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 12),
                                          const Text(
                                            'Mode Gambar & Orientasi',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF8B949E),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              _CmdChip(
                                                label: 'Warna',
                                                icon: Icons.wb_sunny_outlined,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.imageColor,
                                                ),
                                              ),
                                              _CmdChip(
                                                label: 'IR B&W',
                                                icon: Icons.nightlight_round,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.imageBw,
                                                ),
                                              ),
                                              _CmdChip(
                                                label: 'Auto',
                                                icon: Icons.hdr_auto_outlined,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.imageAuto,
                                                ),
                                              ),
                                              _CmdChip(
                                                label: 'Flip',
                                                icon: Icons
                                                    .flip_camera_android_rounded,
                                                onTap: () =>
                                                    _controller.sendControl(
                                                  V380ControlCommand.imageFlip,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                              ),
                            ],
                          ),
                          if (!cfg.isIcam365) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _toggleTalkback,
                              style: FilledButton.styleFrom(
                                backgroundColor: _talkback.isTalking
                                    ? const Color(0xFFDA3633)
                                    : _talkback.isConnecting
                                        ? const Color(0xFFD29922)
                                        : const Color(0xFF21262D),
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                side: BorderSide(
                                  color: _talkback.isTalking
                                      ? const Color(0xFFF85149)
                                      : const Color(0xFF30363D),
                                ),
                              ),
                              icon: _talkback.isConnecting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Icon(
                                      _talkback.isTalking
                                          ? Icons.mic_off_rounded
                                          : Icons.mic_rounded,
                                    ),
                              label: Text(
                                _talkback.isConnecting
                                    ? 'Menghubungkan Mikrofon...'
                                    : _talkback.isTalking
                                        ? 'Berhenti Bicara (Mikrofon Aktif)'
                                        : 'Bicara ke CCTV',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _OverlayMicBtn extends StatelessWidget {
  final TalkbackState state;
  final VoidCallback onTap;

  const _OverlayMicBtn({
    required this.state,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isTalking = state == TalkbackState.talking;
    final isConnecting = state == TalkbackState.connecting;
    return Material(
      color: isTalking
          ? const Color(0xFFDA3633).withValues(alpha: 0.9)
          : Colors.black.withValues(alpha: 0.65),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: isConnecting
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  isTalking ? Icons.mic_rounded : Icons.mic_none_rounded,
                  color: Colors.white,
                  size: 22,
                ),
        ),
      ),
    );
  }
}

class _OverlayCircleBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _OverlayCircleBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.65),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

class _CmdChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _CmdChip({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 15, color: const Color(0xFF58A6FF)),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      backgroundColor: const Color(0xFF21262D),
      side: const BorderSide(color: Color(0xFF30363D)),
      onPressed: onTap,
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../controllers/camera_stream_controller.dart';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/stream_status.dart';
import '../protocol/v380_commands.dart';
import '../widgets/ptz_control_pad.dart';

class LiveViewScreen extends StatefulWidget {
  final CameraConfig initialCamera;
  final Future<CameraConfig?> Function(CameraConfig current) onEditCamera;
  final Future<void> Function(Uint8List jpegBytes) onThumbnailCaptured;

  const LiveViewScreen({
    super.key,
    required this.initialCamera,
    required this.onEditCamera,
    required this.onThumbnailCaptured,
  });

  @override
  State<LiveViewScreen> createState() => _LiveViewScreenState();
}

class _LiveViewScreenState extends State<LiveViewScreen>
    with WidgetsBindingObserver {
  late CameraStreamController _controller;
  bool _landscapeMode = false;
  bool _takingSnapshot = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = CameraStreamController(widget.initialCamera);
    _controller.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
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
        listenable: _controller,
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
                            cfg.ip,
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
                      IconButton(
                        tooltip: 'Sambung ulang',
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: _controller.reconnect,
                      ),
                      IconButton(
                        tooltip: 'Kualitas HD/SD',
                        onPressed:
                            cfg.useCustomRtsp ? null : _controller.toggleQuality,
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
                        if (!isVideoLive)
                          Container(
                            color: Colors.black.withValues(alpha: 0.72),
                            padding: const EdgeInsets.all(20),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (status.phase != StreamPhase.authError)
                                    const CircularProgressIndicator()
                                  else
                                    const Icon(
                                      Icons.lock_outline_rounded,
                                      color: Color(0xFFF85149),
                                      size: 36,
                                    ),
                                  const SizedBox(height: 12),
                                  Text(
                                    status.phase == StreamPhase.streaming
                                        ? 'Memuat frame video...'
                                        : (status.message.isEmpty
                                            ? 'Menghubungkan...'
                                            : status.message),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  if (status.phase == StreamPhase.authError)
                                    FilledButton.icon(
                                      onPressed: _editCamera,
                                      icon: const Icon(Icons.key_rounded),
                                      label: const Text('Atur Password'),
                                    )
                                  else if (status.phase ==
                                          StreamPhase.reconnecting ||
                                      status.phase == StreamPhase.error)
                                    OutlinedButton.icon(
                                      onPressed: _controller.reconnect,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: const Text('Sambung Ulang'),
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
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          PtzControlPad(
                            onCommand: _controller.sendControl,
                            size: 152,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                      onTap: () => _controller.sendControl(
                                        V380ControlCommand.lightOn,
                                      ),
                                    ),
                                    _CmdChip(
                                      label: 'Off',
                                      icon: Icons.lightbulb_outline_rounded,
                                      onTap: () => _controller.sendControl(
                                        V380ControlCommand.lightOff,
                                      ),
                                    ),
                                    _CmdChip(
                                      label: 'Auto',
                                      icon: Icons.auto_mode_rounded,
                                      onTap: () => _controller.sendControl(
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
                                      onTap: () => _controller.sendControl(
                                        V380ControlCommand.imageColor,
                                      ),
                                    ),
                                    _CmdChip(
                                      label: 'IR B&W',
                                      icon: Icons.nightlight_round,
                                      onTap: () => _controller.sendControl(
                                        V380ControlCommand.imageBw,
                                      ),
                                    ),
                                    _CmdChip(
                                      label: 'Auto',
                                      icon: Icons.hdr_auto_outlined,
                                      onTap: () => _controller.sendControl(
                                        V380ControlCommand.imageAuto,
                                      ),
                                    ),
                                    _CmdChip(
                                      label: 'Flip',
                                      icon: Icons.flip_camera_android_rounded,
                                      onTap: () => _controller.sendControl(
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

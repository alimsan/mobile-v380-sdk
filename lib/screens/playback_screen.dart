import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../controllers/playback_controller.dart';
import '../models/camera_config.dart';
import '../models/frame_data.dart';
import '../models/recording_item.dart';
import '../models/stream_status.dart';

class PlaybackScreen extends StatefulWidget {
  final CameraConfig camera;
  final PlaybackController? controller;
  final bool autoInit;

  const PlaybackScreen({
    super.key,
    required this.camera,
    this.controller,
    this.autoInit = true,
  });

  @override
  State<PlaybackScreen> createState() => _PlaybackScreenState();
}

class _PlaybackScreenState extends State<PlaybackScreen> {
  late final PlaybackController _controller;
  late final bool _ownsController;
  bool _landscapeMode = false;
  bool _takingSnapshot = false;
  double? _draggingSliderSec;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      _controller = PlaybackController(widget.camera);
      _ownsController = true;
    }
    if (widget.autoInit) {
      _controller.init();
    }
  }

  @override
  void dispose() {
    if (_landscapeMode) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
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

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _controller.selectedDate,
      firstDate: DateTime(now.year - 2, 1, 1),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked != null && mounted) {
      await _controller.loadRecordings(picked);
    }
  }

  Future<void> _changeDateBy(int deltaDays) async {
    final target = _controller.selectedDate.add(Duration(days: deltaDays));
    final today = DateTime.now();
    final todayOnly = DateTime(today.year, today.month, today.day);
    if (target.isAfter(todayOnly)) return;
    await _controller.loadRecordings(target);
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
                ? 'Snapshot rekaman tersimpan: $path'
                : 'Belum ada frame rekaman untuk disimpan.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _takingSnapshot = false);
    }
  }

  Future<void> _openSdCardSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161B22),
      isScrollControlled: true,
      builder: (_) => SdCardSheet(
        controller: _controller,
        onFormatConfirmed: _executeFormatSdCard,
      ),
    );
  }

  Future<void> _executeFormatSdCard() async {
    final res = await _controller.formatSdCard();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor:
              res.success ? const Color(0xFF238636) : const Color(0xFFB91C1C),
        ),
      );
  }

  String _formatDateLabel(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m/${dt.year}';
  }

  String _formatDurationHms(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final m = (clamped ~/ 60).toString().padLeft(2, '0');
    final s = (clamped % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  bool get _isToday {
    final now = DateTime.now();
    final d = _controller.selectedDate;
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final status = _controller.status;
        final active = _controller.activeRecording;
        final clips = _controller.filteredRecordings;
        final maxSec = active != null && active.duration.inSeconds > 0
            ? active.duration.inSeconds
            : 1;
        final sliderSec = (_draggingSliderSec ??
                _controller.currentOffsetSec.toDouble())
            .clamp(0.0, maxSec.toDouble());

        final codecLabel = switch (status.codec) {
          VideoCodec.h265 => 'H.265',
          VideoCodec.h264 => 'H.264',
          VideoCodec.unknown => '',
        };

        return Scaffold(
          backgroundColor: const Color(0xFF0D1117),
          appBar: _landscapeMode
              ? null
              : AppBar(
                  backgroundColor: const Color(0xFF161B22),
                  titleSpacing: 8,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rekaman • ${widget.camera.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        [
                          _formatDateLabel(_controller.selectedDate),
                          if (status.activeRoute == ActiveRoute.cloudRelay)
                            'Cloud'
                          else if (status.activeRoute == ActiveRoute.lan)
                            'LAN',
                          if (codecLabel.isNotEmpty) codecLabel,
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
                      tooltip: 'Info & Format SD Card',
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: const Icon(Icons.sd_storage_outlined),
                      onPressed: _openSdCardSheet,
                    ),
                    IconButton(
                      tooltip: 'Muat ulang rekaman',
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints:
                          const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _controller.isLoadingRecordings
                          ? null
                          : () => _controller.loadRecordings(
                                _controller.selectedDate,
                                autoPlayLatest: false,
                              ),
                    ),
                  ],
                ),
          body: SafeArea(
            child: Column(
              children: [
                if (_landscapeMode)
                  Expanded(
                    child: _buildVideoStage(
                      status: status,
                      active: active,
                      maxSec: maxSec,
                      sliderSec: sliderSec,
                    ),
                  )
                else ...[
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _buildVideoStage(
                      status: status,
                      active: active,
                      maxSec: maxSec,
                      sliderSec: sliderSec,
                    ),
                  ),
                  _buildTransportControls(
                    active: active,
                    status: status,
                    maxSec: maxSec,
                    sliderSec: sliderSec,
                  ),
                  _buildDateAndFilterBar(),
                  Expanded(
                    child: _buildRecordingList(clips, active),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildVideoStage({
    required PlaybackStatus status,
    required RecordingItem? active,
    required int maxSec,
    required double sliderSec,
  }) {
    final vc = _controller.videoController;
    final showBusyOverlay = active != null &&
        (status.phase == PlaybackPhase.authenticating ||
            status.phase == PlaybackPhase.opening ||
            status.phase == PlaybackPhase.buffering);
    final isError = status.phase == PlaybackPhase.error ||
        status.phase == PlaybackPhase.authError;

    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: Colors.black),
        if (vc != null)
          InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: Center(
              child: Video(
                controller: vc,
                controls: NoVideoControls,
                fit: BoxFit.contain,
              ),
            ),
          ),
        if (active == null && !_controller.isLoadingRecordings)
          const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.video_library_outlined,
                  color: Color(0xFF8B949E),
                  size: 36,
                ),
                SizedBox(height: 8),
                Text(
                  'Pilih klip rekaman di bawah untuk memutar',
                  style: TextStyle(color: Color(0xFF8B949E), fontSize: 12),
                ),
              ],
            ),
          ),
        if (showBusyOverlay)
          Container(
            color: Colors.black.withValues(alpha: 0.65),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    status.message.isNotEmpty
                        ? status.message
                        : 'Menyiapkan rekaman...',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        if (isError)
          Container(
            color: Colors.black.withValues(alpha: 0.78),
            padding: const EdgeInsets.all(16),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Color(0xFFF85149),
                    size: 30,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    status.message,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  if (active != null) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () => _controller.playRecording(active),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Coba Putar Lagi'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (active != null)
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: (status.activeRoute == ActiveRoute.cloudRelay
                            ? const Color(0xFF58A6FF)
                            : const Color(0xFF3FB950))
                        .withValues(alpha: 0.7),
                  ),
                ),
                child: Text(
                  '${status.activeRoute == ActiveRoute.cloudRelay ? 'PLAYBACK • CLOUD' : 'PLAYBACK • LAN'} • ${active.timeRangeLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          right: 10,
          bottom: 10,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: Colors.black.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: _controller.cycleSpeed,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Text(
                      '${_controller.speed == 1.0 ? '1' : _controller.speed}x',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _StageCircleButton(
                icon: _controller.isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                onTap: _controller.toggleMute,
              ),
              const SizedBox(width: 6),
              _StageCircleButton(
                icon: Icons.camera_alt_rounded,
                onTap: _takeSnapshot,
              ),
              const SizedBox(width: 6),
              _StageCircleButton(
                icon: _landscapeMode
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                onTap: _toggleLandscape,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTransportControls({
    required RecordingItem? active,
    required PlaybackStatus status,
    required int maxSec,
    required double sliderSec,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: const BoxDecoration(
        color: Color(0xFF161B22),
        border: Border(bottom: BorderSide(color: Color(0xFF30363D))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                _formatDurationHms(sliderSec.round()),
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF8B949E),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                  ),
                  child: Slider(
                    value: sliderSec,
                    min: 0.0,
                    max: maxSec.toDouble(),
                    onChanged: active == null
                        ? null
                        : (val) => setState(() => _draggingSliderSec = val),
                    onChangeEnd: active == null
                        ? null
                        : (val) {
                            setState(() => _draggingSliderSec = null);
                            _controller.seekToOffset(
                              Duration(seconds: val.round()),
                            );
                          },
                  ),
                ),
              ),
              Text(
                _formatDurationHms(active?.duration.inSeconds ?? 0),
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF8B949E),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: 'Klip sebelumnya',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: _controller.hasPrevious
                    ? _controller.playPrevious
                    : null,
              ),
              IconButton(
                tooltip: 'Mundur 10 detik',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.replay_10_rounded),
                onPressed:
                    active != null ? () => _controller.seekRelative(-10) : null,
              ),
              FilledButton.tonal(
                onPressed: active == null
                    ? null
                    : status.phase == PlaybackPhase.completed
                        ? () => _controller.playRecording(active)
                        : _controller.togglePause,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF238636),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(52, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: Icon(
                  status.phase == PlaybackPhase.completed
                      ? Icons.replay_rounded
                      : status.isPaused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                ),
              ),
              IconButton(
                tooltip: 'Maju 10 detik',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.forward_10_rounded),
                onPressed:
                    active != null ? () => _controller.seekRelative(10) : null,
              ),
              IconButton(
                tooltip: 'Klip berikutnya',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: _controller.hasNext ? _controller.playNext : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDateAndFilterBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      color: const Color(0xFF0D1117),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Hari sebelumnya',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 32),
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: _controller.isLoadingRecordings
                      ? null
                      : () => _changeDateBy(-1),
                ),
                Flexible(
                  child: InkWell(
                    onTap: _controller.isLoadingRecordings ? null : _pickDate,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF161B22),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF30363D)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.calendar_today_rounded,
                            size: 13,
                            color: Color(0xFF58A6FF),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _formatDateLabel(_controller.selectedDate),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Hari berikutnya',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 32),
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: (_controller.isLoadingRecordings || _isToday)
                      ? null
                      : () => _changeDateBy(1),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          ChoiceChip(
            label: const Text('Semua', style: TextStyle(fontSize: 11)),
            selected: _controller.filter == RecordingFilter.all,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (_) => _controller.setFilter(RecordingFilter.all),
          ),
          const SizedBox(width: 6),
          ChoiceChip(
            label: const Text('Alarm', style: TextStyle(fontSize: 11)),
            selected: _controller.filter == RecordingFilter.alarmOnly,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (_) =>
                _controller.setFilter(RecordingFilter.alarmOnly),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordingList(
    List<RecordingItem> clips,
    RecordingItem? active,
  ) {
    if (_controller.isLoadingRecordings) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_controller.listError != null && clips.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                color: Color(0xFF8B949E),
                size: 36,
              ),
              const SizedBox(height: 8),
              Text(
                _controller.listError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF8B949E), fontSize: 12),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () =>
                    _controller.loadRecordings(_controller.selectedDate),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    if (clips.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.videocam_off_outlined,
              size: 40,
              color: Color(0xFF8B949E),
            ),
            const SizedBox(height: 8),
            Text(
              _controller.filter == RecordingFilter.alarmOnly
                  ? 'Tidak ada rekaman alarm pada tanggal ini'
                  : 'Tidak ada rekaman pada tanggal ini',
              style: const TextStyle(color: Color(0xFF8B949E), fontSize: 13),
            ),
          ],
        ),
      );
    }

    // Tampilkan urutan terbaru di atas agar mudah diakses.
    final displayClips = clips.reversed.toList(growable: false);

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
      itemCount: displayClips.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = displayClips[index];
        final isSelected = item == active;
        final accent = item.isAlarm
            ? const Color(0xFFF59E0B)
            : const Color(0xFF3FB950);

        return Material(
          color: isSelected
              ? const Color(0xFF1F2937)
              : const Color(0xFF161B22),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _controller.playRecording(item),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFF3FB950)
                      : const Color(0xFF30363D),
                  width: isSelected ? 1.4 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      isSelected
                          ? Icons.play_arrow_rounded
                          : item.isAlarm
                              ? Icons.notification_important_outlined
                              : Icons.movie_outlined,
                      color: isSelected ? const Color(0xFF3FB950) : accent,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.timeRangeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Durasi ${item.durationLabel}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF8B949E),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      item.isAlarm ? 'Alarm' : 'Normal',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StageCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _StageCircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.62),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }
}

/// Sheet informasi kapasitas SD Card & tombol Format SD Card dengan konfirmasi ganda.
class SdCardSheet extends StatelessWidget {
  final PlaybackController controller;
  final Future<void> Function() onFormatConfirmed;

  const SdCardSheet({
    super.key,
    required this.controller,
    required this.onFormatConfirmed,
  });

  Future<void> _confirmDoubleFormat(BuildContext context) async {
    final step1 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('Format SD Card?'),
        content: const Text(
          'Semua rekaman video di kartu SD kamera akan dihapus permanen. Lanjutkan?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD29922),
              foregroundColor: Colors.black,
            ),
            child: const Text('Lanjut'),
          ),
        ],
      ),
    );
    if (step1 != true || !context.mounted) return;

    final step2 = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('Konfirmasi Terakhir'),
        content: const Text(
          'Data yang sudah diformat tidak dapat dikembalikan. Yakin format SD Card sekarang?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF85149),
              foregroundColor: Colors.white,
            ),
            child: const Text('Ya, Format Sekarang'),
          ),
        ],
      ),
    );
    if (step2 != true || !context.mounted) return;

    Navigator.of(context).pop();
    await onFormatConfirmed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final info = controller.sdCardInfo;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.sd_storage_rounded,
                    color: Color(0xFF58A6FF),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Penyimpanan SD Card',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh Info',
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: controller.isLoadingSdInfo
                        ? null
                        : controller.loadSdCardInfo,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (controller.isLoadingSdInfo)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (info == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    controller.sdError ??
                        'Info SD Card belum tersedia. Tekan Refresh.',
                    style:
                        const TextStyle(color: Color(0xFF8B949E), fontSize: 12),
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1117),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF30363D)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              info.hasSdCard
                                  ? 'SD Card Terpasang'
                                  : 'SD Card Tidak Terdeteksi',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: info.hasSdCard
                                    ? const Color(0xFF3FB950)
                                    : const Color(0xFFF85149),
                              ),
                            ),
                          ),
                          if (info.hasSdCard) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${info.usedGbLabel} / ${info.totalGbLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF8B949E),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (info.hasSdCard) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: info.usedFraction,
                            minHeight: 8,
                            backgroundColor: const Color(0xFF21262D),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Sisa ruang kosong: ${info.freeGbLabel}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFC9D1D9),
                          ),
                        ),
                      ],
                      if (info.firmwareVersion.isNotEmpty ||
                          info.cameraClock.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        const Divider(height: 1, color: Color(0xFF30363D)),
                        const SizedBox(height: 8),
                        if (info.firmwareVersion.isNotEmpty)
                          Text(
                            'Firmware: ${info.firmwareVersion}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF8B949E),
                            ),
                          ),
                        if (info.cameraClock.isNotEmpty)
                          Text(
                            'Waktu Kamera: ${info.cameraClock}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF8B949E),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: (!info.hasSdCard || controller.isFormattingSd)
                      ? null
                      : () => _confirmDoubleFormat(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDA3633),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: controller.isFormattingSd
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.delete_forever_rounded),
                  label: Text(
                    controller.isFormattingSd
                        ? 'Memformat SD Card...'
                        : 'Format SD Card',
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

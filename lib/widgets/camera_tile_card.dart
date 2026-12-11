import 'dart:io';
import 'package:flutter/material.dart';
import '../controllers/thumbnail_manager.dart';
import '../models/camera_config.dart';

class CameraTileCard extends StatelessWidget {
  final CameraConfig config;
  final CameraThumbnailState thumbnailState;
  final VoidCallback onOpenLive;
  final VoidCallback? onOpenPlayback;
  final VoidCallback onEdit;
  final VoidCallback onRefreshThumbnail;

  const CameraTileCard({
    super.key,
    required this.config,
    required this.thumbnailState,
    required this.onOpenLive,
    this.onOpenPlayback,
    required this.onEdit,
    required this.onRefreshThumbnail,
  });

  String _formatAge(DateTime capturedAt) {
    final diff = DateTime.now().difference(capturedAt);
    if (diff.inSeconds < 60) return 'Baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} mnt lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    return '${diff.inDays} hr lalu';
  }

  @override
  Widget build(BuildContext context) {
    final info = thumbnailState.info;
    final hasThumb = info.exists;
    final isCapturing = thumbnailState.isCapturing;
    final isAuthError = thumbnailState.isAuthError;

    return Card(
      color: const Color(0xFF161B22),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isAuthError
              ? const Color(0xFFF85149)
              : const Color(0xFF30363D),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: GestureDetector(
              onTap: onOpenLive,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: const Color(0xFF0B0E14)),
                  if (hasThumb)
                    Image.file(
                      File(info.filePath!),
                      key: ValueKey('${info.filePath}_${info.revision}'),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Color(0xFF8B949E),
                          size: 32,
                        ),
                      ),
                    ),
                  if (!hasThumb && !isCapturing && !isAuthError)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_outlined,
                            color: Color(0xFF8B949E),
                            size: 32,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            thumbnailState.errorMessage ??
                                'Ketuk untuk buka live stream',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF8B949E),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!hasThumb && isCapturing)
                    Container(
                      color: Colors.black.withValues(alpha: 0.68),
                      child: const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2.2),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Mengambil thumbnail...',
                              style: TextStyle(
                                color: Color(0xFFE6EDF3),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (isAuthError)
                    Container(
                      color: Colors.black.withValues(alpha: 0.76),
                      padding: const EdgeInsets.all(14),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.lock_outline_rounded,
                              color: Color(0xFFF85149),
                              size: 26,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              thumbnailState.errorMessage ??
                                  'Autentikasi gagal',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFE6EDF3),
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: onEdit,
                              icon: const Icon(Icons.key_rounded, size: 15),
                              label: const Text('Atur Password'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (hasThumb && !isAuthError)
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.52),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${config.name}  •  ${config.ip.isNotEmpty ? config.ip : (config.cloudDeviceId.isNotEmpty ? config.cloudDeviceId : '-')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        if (config.isIcam365) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0C4A6E)
                                  .withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: const Color(0xFF38BDF8)
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                            child: const Text(
                              'iCam365',
                              style: TextStyle(
                                color: Color(0xFFE0F2FE),
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        _ThumbnailBadge(
                          hasThumb: hasThumb,
                          isCapturing: isCapturing,
                          isAuthError: isAuthError,
                          isExpired: info.isExpired(),
                          captureSeconds: config.thumbnailCaptureSeconds,
                        ),
                      ],
                    ),
                  ),
                  if (info.capturedAt != null)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _formatAge(info.capturedAt!),
                          style: const TextStyle(
                            color: Color(0xFFC9D1D9),
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompactTile = constraints.maxWidth < 235;
                if (isCompactTile) {
                  return Row(
                    children: [
                      if (!config.useCustomRtsp && onOpenPlayback != null)
                        IconButton(
                          tooltip: 'Rekaman SD Card',
                          icon: const Icon(
                            Icons.history_rounded,
                            size: 19,
                            color: Color(0xFF58A6FF),
                          ),
                          onPressed: onOpenPlayback,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 32,
                          ),
                        ),
                      PopupMenuButton<String>(
                        tooltip: 'Menu kamera',
                        icon: const Icon(
                          Icons.more_vert,
                          size: 19,
                          color: Color(0xFFC9D1D9),
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 32,
                        ),
                        color: const Color(0xFF161B22),
                        onSelected: (value) {
                          if (value == 'refresh' && !isCapturing) {
                            onRefreshThumbnail();
                          }
                          if (value == 'edit') onEdit();
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: 'refresh',
                            enabled: !isCapturing,
                            child: const Text('Perbarui Thumbnail'),
                          ),
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit Kamera'),
                          ),
                        ],
                      ),
                      const Spacer(),
                      FilledButton.tonalIcon(
                        onPressed: onOpenLive,
                        icon: const Icon(Icons.videocam_rounded, size: 15),
                        label: const Text('Live'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF238636),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 32),
                          textStyle: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        config.useCustomRtsp
                            ? 'RTSP Custom'
                            : (config.isIcam365
                                ? 'UUID ${config.cloudDeviceId.isEmpty ? '-' : config.cloudDeviceId}'
                                : 'ID ${config.deviceId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF8B949E),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    if (!config.useCustomRtsp &&
                        !config.isIcam365 &&
                        onOpenPlayback != null)
                      IconButton(
                        tooltip: 'Rekaman SD Card',
                        icon: const Icon(
                          Icons.history_rounded,
                          size: 20,
                          color: Color(0xFF58A6FF),
                        ),
                        onPressed: onOpenPlayback,
                        visualDensity: VisualDensity.compact,
                      ),
                    IconButton(
                      tooltip: 'Perbarui thumbnail',
                      icon: isCapturing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              size: 20,
                              color: Color(0xFFC9D1D9),
                            ),
                      onPressed: isCapturing ? null : onRefreshThumbnail,
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: 'Edit kamera',
                      icon: const Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: Color(0xFFC9D1D9),
                      ),
                      onPressed: onEdit,
                      visualDensity: VisualDensity.compact,
                    ),
                    FilledButton.tonalIcon(
                      onPressed: onOpenLive,
                      icon: const Icon(Icons.videocam_rounded, size: 16),
                      label: const Text('Live'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF238636),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ThumbnailBadge extends StatelessWidget {
  final bool hasThumb;
  final bool isCapturing;
  final bool isAuthError;
  final bool isExpired;
  final int captureSeconds;

  const _ThumbnailBadge({
    required this.hasThumb,
    required this.isCapturing,
    required this.isAuthError,
    required this.isExpired,
    required this.captureSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final Color dotColor;
    final String label;
    if (isAuthError) {
      dotColor = const Color(0xFFF85149);
      label = 'AUTH GAGAL';
    } else if (isCapturing) {
      dotColor = const Color(0xFFD29922);
      label = hasThumb ? 'MEMPERBARUI...' : 'CAPTURE ${captureSeconds}D...';
    } else if (hasThumb) {
      dotColor = isExpired ? const Color(0xFFD29922) : const Color(0xFF3FB950);
      label = isExpired ? 'STALE' : 'PREVIEW';
    } else {
      dotColor = const Color(0xFF8B949E);
      label = 'SIAP';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dotColor.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isCapturing)
            SizedBox(
              width: 9,
              height: 9,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: dotColor,
              ),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
            ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

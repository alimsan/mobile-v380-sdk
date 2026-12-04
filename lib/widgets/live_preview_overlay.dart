import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/stream_status.dart';

class LivePreviewOverlay extends StatelessWidget {
  final bool isVideoLive;
  final StreamStatus status;
  final String? thumbnailPath;
  final int thumbnailRevision;
  final Uint8List? memoryPreviewBytes;
  final VoidCallback onEditCamera;
  final VoidCallback onReconnect;

  const LivePreviewOverlay({
    super.key,
    required this.isVideoLive,
    required this.status,
    this.thumbnailPath,
    this.thumbnailRevision = 0,
    this.memoryPreviewBytes,
    required this.onEditCamera,
    required this.onReconnect,
  });

  String _stageMessage() {
    return switch (status.phase) {
      StreamPhase.authenticating => 'Autentikasi ke kamera...',
      StreamPhase.connecting => 'Menghubungkan ke CCTV...',
      StreamPhase.buffering => 'Menunggu frame live...',
      StreamPhase.streaming => 'Menyiapkan tampilan live...',
      _ => status.message.isNotEmpty
          ? status.message
          : 'Menghubungkan ke CCTV...',
    };
  }

  @override
  Widget build(BuildContext context) {
    final hasMemory =
        memoryPreviewBytes != null && memoryPreviewBytes!.isNotEmpty;
    final hasFile = !hasMemory &&
        thumbnailPath != null &&
        thumbnailPath!.isNotEmpty &&
        File(thumbnailPath!).existsSync();
    final hasPreview = hasMemory || hasFile;
    final isAuthError = status.phase == StreamPhase.authError;
    final isReconnectOrError =
        status.phase == StreamPhase.reconnecting ||
        status.phase == StreamPhase.error;

    return IgnorePointer(
      ignoring: isVideoLive,
      child: AnimatedOpacity(
        opacity: isVideoLive ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Colors.black),
            if (hasMemory)
              Image.memory(
                memoryPreviewBytes!,
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
              )
            else if (hasFile)
              Image.file(
                File(thumbnailPath!),
                key: ValueKey('${thumbnailPath}_$thumbnailRevision'),
                fit: BoxFit.contain,
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            Container(
              color: Colors.black.withValues(alpha: hasPreview ? 0.35 : 0.72),
            ),
            if (hasPreview && !isAuthError && !isVideoLive)
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFFD29922).withValues(alpha: 0.7),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 8,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xFFD29922),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      SizedBox(width: 6),
                      Text(
                        'PREVIEW • MEMUAT LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: _buildStatusCard(isAuthError, isReconnectOrError),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard(bool isAuthError, bool isReconnectOrError) {
    if (isAuthError) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: const Color(0xFFF85149).withValues(alpha: 0.6),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.lock_outline_rounded,
              color: Color(0xFFF85149),
              size: 34,
            ),
            const SizedBox(height: 10),
            Text(
              status.message.isEmpty ? 'Autentikasi gagal' : status.message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onEditCamera,
              icon: const Icon(Icons.key_rounded),
              label: const Text('Atur Password'),
            ),
          ],
        ),
      );
    }

    if (isReconnectOrError) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF30363D)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status.phase == StreamPhase.reconnecting)
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              )
            else
              const Icon(
                Icons.error_outline_rounded,
                color: Color(0xFFF85149),
                size: 28,
              ),
            const SizedBox(height: 10),
            Text(
              status.message.isEmpty
                  ? 'Koneksi terputus, menyambung ulang...'
                  : status.message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onReconnect,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Sambung Ulang'),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              _stageMessage(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

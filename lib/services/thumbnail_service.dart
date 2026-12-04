import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThumbnailInfo {
  final String cameraId;
  final String? filePath;
  final DateTime? capturedAt;
  final int revision;

  const ThumbnailInfo({
    required this.cameraId,
    this.filePath,
    this.capturedAt,
    this.revision = 0,
  });

  bool get exists => filePath != null && capturedAt != null;

  bool isExpired({
    Duration maxAge = ThumbnailService.maxAge,
    DateTime? now,
  }) {
    final ts = capturedAt;
    if (ts == null) return true;
    return (now ?? DateTime.now()).difference(ts) > maxAge;
  }
}

class ThumbnailService {
  static const Duration maxAge = Duration(hours: 1);
  static const String _tsPrefPrefix = 'v380_thumb_ts_';

  final Future<Directory> Function()? baseDirProvider;

  ThumbnailService({this.baseDirProvider});

  Future<Directory> _thumbnailDir() async {
    final base =
        await (baseDirProvider?.call() ?? getApplicationDocumentsDirectory());
    final dir = Directory('${base.path}/thumbnails');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _safeId(String cameraId) =>
      cameraId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  Future<File> _fileFor(String cameraId) async {
    final dir = await _thumbnailDir();
    return File('${dir.path}/thumb_${_safeId(cameraId)}.jpg');
  }

  Future<ThumbnailInfo> loadThumbnail(
    String cameraId, {
    int revision = 0,
  }) async {
    final file = await _fileFor(cameraId);
    if (!await file.exists()) {
      return ThumbnailInfo(cameraId: cameraId, revision: revision);
    }

    final length = await file.length();
    if (length <= 0) {
      return ThumbnailInfo(cameraId: cameraId, revision: revision);
    }

    final prefs = await SharedPreferences.getInstance();
    final epochMs = prefs.getInt('$_tsPrefPrefix$cameraId');
    final capturedAt = epochMs != null
        ? DateTime.fromMillisecondsSinceEpoch(epochMs)
        : await file.lastModified();

    return ThumbnailInfo(
      cameraId: cameraId,
      filePath: file.path,
      capturedAt: capturedAt,
      revision: revision,
    );
  }

  Future<ThumbnailInfo> saveThumbnail(
    String cameraId,
    Uint8List jpegBytes, {
    int previousRevision = 0,
    DateTime? capturedAt,
  }) async {
    final file = await _fileFor(cameraId);
    final tempFile = File('${file.path}.tmp');
    await tempFile.writeAsBytes(jpegBytes, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tempFile.rename(file.path);

    final stamp = capturedAt ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_tsPrefPrefix$cameraId', stamp.millisecondsSinceEpoch);

    _evictImageCache(file);

    return ThumbnailInfo(
      cameraId: cameraId,
      filePath: file.path,
      capturedAt: stamp,
      revision: previousRevision + 1,
    );
  }

  Future<void> deleteThumbnail(String cameraId) async {
    final file = await _fileFor(cameraId);
    if (await file.exists()) {
      _evictImageCache(file);
      await file.delete();
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_tsPrefPrefix$cameraId');
  }

  void _evictImageCache(File file) {
    try {
      PaintingBinding.instance.imageCache.evict(FileImage(file));
    } catch (_) {
      // Safe no-op in pure Dart / non-widget tests.
    }
  }
}

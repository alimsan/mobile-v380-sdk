import 'dart:io';
import 'dart:typed_data';
import 'package:cctv380_pro/services/thumbnail_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ThumbnailService', () {
    late Directory tempDir;
    late ThumbnailService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('cctv380_thumb_test_');
      service = ThumbnailService(baseDirProvider: () async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('returns exists=false and isExpired=true when thumbnail is missing', () async {
      final info = await service.loadThumbnail('cam_1');
      expect(info.exists, isFalse);
      expect(info.isExpired(), isTrue);
    });

    test('saves and loads thumbnail within 1 hour as fresh', () async {
      final now = DateTime.now();
      final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02]);
      final saved = await service.saveThumbnail(
        'cam_1',
        bytes,
        previousRevision: 0,
        capturedAt: now,
      );

      expect(saved.exists, isTrue);
      expect(saved.revision, 1);
      expect(saved.isExpired(now: now.add(const Duration(minutes: 30))), isFalse);

      final loaded = await service.loadThumbnail('cam_1', revision: saved.revision);
      expect(loaded.exists, isTrue);
      expect(loaded.filePath, isNotNull);
      expect(await File(loaded.filePath!).readAsBytes(), equals(bytes));
      expect(loaded.isExpired(now: now.add(const Duration(minutes: 59))), isFalse);
    });

    test('marks thumbnail expired when older than 1 hour while keeping exists=true', () async {
      final oldTime = DateTime.now().subtract(const Duration(minutes: 65));
      final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      await service.saveThumbnail('cam_2', bytes, capturedAt: oldTime);

      final loaded = await service.loadThumbnail('cam_2');
      expect(loaded.exists, isTrue);
      expect(loaded.isExpired(), isTrue);
    });
  });
}

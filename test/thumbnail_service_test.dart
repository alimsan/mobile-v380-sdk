import 'dart:io';
import 'dart:typed_data';
import 'package:cctv380_pro/services/thumbnail_frame_validator.dart';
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

  group('ThumbnailFrameValidator', () {
    Uint8List solidRgba(int width, int height, int r, int g, int b) {
      final buf = Uint8List(width * height * 4);
      for (int i = 0; i < width * height; i++) {
        final off = i * 4;
        buf[off] = r;
        buf[off + 1] = g;
        buf[off + 2] = b;
        buf[off + 3] = 255;
      }
      return buf;
    }

    test('rejects solid black and flat grey ghosted frames', () {
      expect(
        ThumbnailFrameValidator.hasVisualDetail(solidRgba(32, 18, 0, 0, 0)),
        isFalse,
      );
      expect(
        ThumbnailFrameValidator.hasVisualDetail(solidRgba(32, 18, 128, 128, 128)),
        isFalse,
      );

      // Grey error-concealed frame with minor faint ±4 artifacts
      final faintGrey = solidRgba(32, 18, 128, 128, 128);
      for (int i = 0; i < 32 * 18; i++) {
        final v = 128 + ((i % 3) - 1) * 4;
        faintGrey[i * 4] = v;
        faintGrey[i * 4 + 1] = v;
        faintGrey[i * 4 + 2] = v;
      }
      expect(ThumbnailFrameValidator.hasVisualDetail(faintGrey), isFalse);
    });

    test('accepts dark night IR scene with illuminated objects and daylight scene', () {
      // Dark IR scene (~18 luma background) with bright walls/objects & OSD timestamp
      final nightIr = solidRgba(32, 18, 16, 16, 16);
      for (int i = 0; i < 32 * 18; i++) {
        if (i % 4 == 0 || (i >= 60 && i <= 150)) {
          nightIr[i * 4] = 175;
          nightIr[i * 4 + 1] = 175;
          nightIr[i * 4 + 2] = 175;
        }
      }
      expect(ThumbnailFrameValidator.hasVisualDetail(nightIr), isTrue);

      // Normal daylight scene with varied brightness/colors
      final daylight = Uint8List(32 * 18 * 4);
      for (int y = 0; y < 18; y++) {
        for (int x = 0; x < 32; x++) {
          final off = (y * 32 + x) * 4;
          daylight[off] = (x * 7 + y * 5) & 0xFF;
          daylight[off + 1] = (40 + y * 10) & 0xFF;
          daylight[off + 2] = (200 - x * 5) & 0xFF;
          daylight[off + 3] = 255;
        }
      }
      expect(ThumbnailFrameValidator.hasVisualDetail(daylight), isTrue);
    });

    test('classifies empty, flatGrey, flatDarkOrUniform, and validDetail frames accurately', () {
      expect(
        ThumbnailFrameValidator.classifyRgba(Uint8List(0)),
        FrameVisualStatus.invalid,
      );

      expect(
        ThumbnailFrameValidator.classifyRgba(solidRgba(32, 18, 128, 128, 128)),
        FrameVisualStatus.flatGrey,
      );

      final faintGrey = solidRgba(32, 18, 128, 128, 128);
      for (int i = 0; i < 32 * 18; i++) {
        final v = 128 + ((i % 3) - 1) * 4;
        faintGrey[i * 4] = v;
        faintGrey[i * 4 + 1] = v;
        faintGrey[i * 4 + 2] = v;
      }
      expect(
        ThumbnailFrameValidator.classifyRgba(faintGrey),
        FrameVisualStatus.flatGrey,
      );

      expect(
        ThumbnailFrameValidator.classifyRgba(solidRgba(32, 18, 0, 0, 0)),
        FrameVisualStatus.flatDarkOrUniform,
      );
      expect(
        ThumbnailFrameValidator.classifyRgba(solidRgba(32, 18, 240, 240, 240)),
        FrameVisualStatus.flatDarkOrUniform,
      );

      final nightIr = solidRgba(32, 18, 16, 16, 16);
      for (int i = 0; i < 32 * 18; i++) {
        if (i % 4 == 0 || (i >= 60 && i <= 150)) {
          nightIr[i * 4] = 175;
          nightIr[i * 4 + 1] = 175;
          nightIr[i * 4 + 2] = 175;
        }
      }
      expect(
        ThumbnailFrameValidator.classifyRgba(nightIr),
        FrameVisualStatus.validDetail,
      );

      final daylight = Uint8List(32 * 18 * 4);
      for (int y = 0; y < 18; y++) {
        for (int x = 0; x < 32; x++) {
          final off = (y * 32 + x) * 4;
          daylight[off] = (x * 7 + y * 5) & 0xFF;
          daylight[off + 1] = (40 + y * 10) & 0xFF;
          daylight[off + 2] = (200 - x * 5) & 0xFF;
          daylight[off + 3] = 255;
        }
      }
      expect(
        ThumbnailFrameValidator.classifyRgba(daylight),
        FrameVisualStatus.validDetail,
      );
    });
  });
}

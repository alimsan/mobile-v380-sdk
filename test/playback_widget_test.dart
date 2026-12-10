import 'package:cctv380_pro/controllers/playback_controller.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/models/recording_item.dart';
import 'package:cctv380_pro/models/stream_status.dart';
import 'package:cctv380_pro/protocol/v380_playback_client.dart';
import 'package:cctv380_pro/screens/playback_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'PlaybackScreen renders cleanly on 360x800, filters Alarm/Semua, and requires double confirmation before Format SD Card',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const cam = CameraConfig(
        id: 'cam_pb',
        name: 'Kamera Teras',
        ip: '192.168.1.8',
        deviceId: 88609295,
      );

      final mockItems = [
        RecordingItem(
          fileId: 1001,
          recordType: RecordingType.continuous,
          startTime: DateTime(2026, 12, 11, 1, 0, 0),
          endTime: DateTime(2026, 12, 11, 1, 4, 0),
        ),
        RecordingItem(
          fileId: 1002,
          recordType: RecordingType.alarm,
          startTime: DateTime(2026, 12, 11, 1, 10, 0),
          endTime: DateTime(2026, 12, 11, 1, 12, 0),
        ),
      ];

      int formatCalls = 0;

      final controller = PlaybackController(
        cam,
        initialDate: DateTime(2026, 12, 11),
        initializePlayer: false,
        recordingsFetcher: (cfg, date, {cachedEndpoint}) async => (
          items: mockItems,
          endpoint: const V380PlaybackEndpoint(
            ip: '192.168.1.8',
            port: 8800,
            deviceVersion: 31,
            authTicket: 123,
            sessionId: 1,
            useCloudRelay: false,
            activeRoute: ActiveRoute.lan,
          ),
          error: null,
          isAuthError: false,
        ),
        sdInfoFetcher: (cfg, {cachedEndpoint}) async => (
          info: const SdCardInfo(
            hasSdCard: true,
            totalMb: 30420,
            freeMb: 15000,
            firmwareVersion: 'AppEV3L_V2_V1.0.1.5',
            cameraClock: '2026-12-11 01:20:00',
          ),
          endpoint: cachedEndpoint,
          error: null,
        ),
        sdFormatter: (cfg, {cachedEndpoint}) async {
          formatCalls++;
          return (success: true, message: 'SD Card berhasil diformat.');
        },
      );

      await controller.init(autoPlayLatest: false);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
          home: PlaybackScreen(
            camera: cam,
            controller: controller,
            autoInit: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('01:00:00 - 01:04:00'), findsOneWidget);
      expect(find.text('01:10:00 - 01:12:00'), findsOneWidget);

      // Filter Alarm saja
      await tester.tap(find.text('Alarm').first);
      await tester.pump();
      expect(find.text('01:00:00 - 01:04:00'), findsNothing);
      expect(find.text('01:10:00 - 01:12:00'), findsOneWidget);

      // Kembali ke Semua
      await tester.tap(find.text('Semua'));
      await tester.pump();
      expect(find.text('01:00:00 - 01:04:00'), findsOneWidget);

      // Buka Sheet SD Card
      await tester.tap(find.byIcon(Icons.sd_storage_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('SD Card Terpasang'), findsOneWidget);
      expect(find.text('Format SD Card'), findsOneWidget);

      // Tap Format SD Card -> muncul konfirmasi tahap 1
      await tester.tap(find.text('Format SD Card'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Format SD Card?'), findsOneWidget);
      expect(formatCalls, 0);

      // Batalkan pada tahap 1 -> formatCalls tetap 0
      await tester.tap(find.text('Batal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(formatCalls, 0);

      // Tap Format -> Lanjut (tahap 1) -> Konfirmasi Terakhir (tahap 2)
      await tester.tap(find.text('Format SD Card'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Lanjut'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Konfirmasi Terakhir'), findsOneWidget);
      expect(formatCalls, 0);

      await tester.tap(find.text('Ya, Format Sekarang'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(formatCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );
}

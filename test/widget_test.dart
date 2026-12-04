import 'dart:typed_data';
import 'package:cctv380_pro/config/env_config.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/models/stream_status.dart';
import 'package:cctv380_pro/protocol/v380_discovery.dart';
import 'package:cctv380_pro/screens/camera_form_dialog.dart';
import 'package:cctv380_pro/screens/home_screen.dart';
import 'package:cctv380_pro/widgets/live_preview_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('EnvConfig.camerasFromMap parses configured cameras, thumbnail seconds, and clamping', () {
    final cams = EnvConfig.camerasFromMap({
      'CCTV_THUMBNAIL_SECONDS': '9',
      'CCTV_1_ID': 'cam_1',
      'CCTV_1_NAME': 'Kamera Depan',
      'CCTV_1_IP': '192.168.1.100',
      'CCTV_1_PORT': '8800',
      'CCTV_1_DEVICE_ID': '12345678',
      'CCTV_1_MAC': 'aa:bb:cc:dd:ee:01',
      'CCTV_1_USERNAME': 'admin',
      'CCTV_1_PASSWORD': 'test_password',
      'CCTV_1_HD': 'true',
      'CCTV_1_THUMBNAIL_SECONDS': '12',
      'CCTV_1_MODE': 'cloud',
      'CCTV_2_IP': '192.168.1.101',
      'CCTV_2_DEVICE_ID': '87654321',
      'CCTV_2_PASSWORD': 'test_password_2',
      'CCTV_2_HD': 'false',
      'CCTV_2_MODE': 'lan',
      'CCTV_3_IP': '192.168.1.102',
      'CCTV_3_DEVICE_ID': '11112222',
      'CCTV_3_THUMBNAIL_SECONDS': '0',
      'CCTV_4_IP': '192.168.1.103',
      'CCTV_4_DEVICE_ID': '33334444',
      'CCTV_4_THUMBNAIL_SECONDS': '999',
    });

    expect(cams.length, 4);
    expect(cams[0].id, 'cam_1');
    expect(cams[0].ip, '192.168.1.100');
    expect(cams[0].deviceId, 12345678);
    expect(cams[0].password, 'test_password');
    expect(cams[0].hdQuality, isTrue);
    expect(cams[0].thumbnailCaptureSeconds, 12);
    expect(cams[0].connectionMode, ConnectionMode.cloudRelay);

    expect(cams[1].id, 'cam_87654321');
    expect(cams[1].name, 'CCTV 2');
    expect(cams[1].hdQuality, isFalse);
    expect(cams[1].thumbnailCaptureSeconds, 9);
    expect(cams[1].connectionMode, ConnectionMode.lanOnly);

    expect(cams[2].connectionMode, ConnectionMode.auto);

    expect(cams[2].thumbnailCaptureSeconds, CameraConfig.minThumbnailCaptureSeconds);
    expect(cams[3].thumbnailCaptureSeconds, CameraConfig.maxThumbnailCaptureSeconds);

    cams[0] = cams[0].copyWith(name: 'Updated');
    expect(cams[0].name, 'Updated');
  });

  test('CameraConfig JSON round-trips thumbnailCaptureSeconds, connectionMode, and defaults safely', () {
    const cam = CameraConfig(
      id: 'cam_1',
      name: 'Cam 1',
      ip: '192.168.1.100',
      deviceId: 12345678,
      thumbnailCaptureSeconds: 15,
      connectionMode: ConnectionMode.cloudRelay,
    );
    final decoded = CameraConfig.fromJson(cam.toJson());
    expect(decoded.thumbnailCaptureSeconds, 15);
    expect(decoded.connectionMode, ConnectionMode.cloudRelay);

    final legacyJson = cam.toJson()
      ..remove('thumbnailCaptureSeconds')
      ..remove('connectionMode');
    final decodedLegacy = CameraConfig.fromJson(legacyJson);
    expect(
      decodedLegacy.thumbnailCaptureSeconds,
      CameraConfig.defaultThumbnailCaptureSeconds,
    );
    expect(decodedLegacy.connectionMode, ConnectionMode.auto);
  });

  test('EnvConfig.parseDotEnv parses comments, quotes, and CRLF cleanly', () {
    final parsed = EnvConfig.parseDotEnv('''
# Comment line
CCTV_1_IP=192.168.1.100
CCTV_1_NAME="Kamera Teras"
CCTV_1_PASSWORD='secret#123' # inline comment ignored cleanly when quoted
export CCTV_1_PORT=8800
''');
    expect(parsed['CCTV_1_IP'], '192.168.1.100');
    expect(parsed['CCTV_1_NAME'], 'Kamera Teras');
    expect(parsed['CCTV_1_PASSWORD'], 'secret#123');
    expect(parsed['CCTV_1_PORT'], '8800');
  });

  test('CameraConfig.defaultCameras returns mutable list without .env', () {
    final cams = CameraConfig.defaultCameras();
    expect(cams, isA<List<CameraConfig>>());
    expect(
      () => cams.add(
        const CameraConfig(
          id: 'cam_tmp',
          name: 'Tmp',
          ip: '192.168.1.200',
          deviceId: 11223344,
        ),
      ),
      returnsNormally,
    );
  });

  test('V380Discovery.parseResponse parses NVDEVRESULT payload', () {
    const sample =
        'NVDEVRESULT^200^aa:bb:cc:dd:ee:01^192.168.1.100^255.255.255.0^192.168.1.1^5040^5050^5051^8800^7050^5040^12345678^0^1000';
    final dev = V380Discovery.parseResponse(sample, '192.168.1.100');
    expect(dev, isNotNull);
    expect(dev!.ip, '192.168.1.100');
    expect(dev.mac, 'aa:bb:cc:dd:ee:01');
    expect(dev.port, 8800);
    expect(dev.deviceId, 12345678);
  });

  testWidgets('CameraFormDialog confirms before deleting and submits edited thumbnail seconds', (tester) async {
    int deleteCount = 0;
    CameraConfig? saved;
    const initial = CameraConfig(
      id: 'cam_test',
      name: 'Kamera Uji',
      ip: '192.168.1.100',
      deviceId: 12345678,
      thumbnailCaptureSeconds: 6,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                saved = await showDialog<CameraConfig>(
                  context: context,
                  builder: (_) => CameraFormDialog(
                    initial: initial,
                    onDelete: () => deleteCount++,
                  ),
                );
              },
              child: const Text('Buka Form'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Buka Form'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Tap Hapus -> must show confirmation dialog and NOT delete yet
    await tester.tap(find.text('Hapus'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Hapus Kamera?'), findsOneWidget);
    expect(deleteCount, 0);

    // Cancel confirmation -> dialog closes, still not deleted
    await tester.tap(find.text('Batal').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Hapus Kamera?'), findsNothing);
    expect(deleteCount, 0);

    // Edit thumbnail seconds -> Simpan returns updated config
    final thumbField = find.widgetWithText(
      TextFormField,
      'Durasi Ambil Thumbnail (detik)',
    );
    await tester.ensureVisible(thumbField);
    await tester.enterText(thumbField, '11');
    await tester.tap(find.text('Simpan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(saved, isNotNull);
    expect(saved!.thumbnailCaptureSeconds, 11);

    // Re-open form and confirm deletion
    await tester.tap(find.text('Buka Form'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Hapus'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Hapus').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(deleteCount, 1);
  });

  testWidgets('HomeScreen AppBar renders cleanly on narrow 360x800 viewport without overflow', (tester) async {
    SharedPreferences.setMockInitialValues({'v380_cameras_v1': '[]'});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: HomeScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tester.takeException(), isNull);
    expect(find.text('CCTV380 Local'), findsOneWidget);
    final appBarFinder = find.byType(AppBar);
    expect(
      find.descendant(
        of: appBarFinder,
        matching: find.byIcon(Icons.grid_view_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: appBarFinder,
        matching: find.byIcon(Icons.sync_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: appBarFinder,
        matching: find.byIcon(Icons.radar_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: appBarFinder,
        matching: find.byIcon(Icons.add_circle_outline_rounded),
      ),
      findsOneWidget,
    );
  });

  testWidgets('LivePreviewOverlay shows preview while loading and fades out when live', (tester) async {
    // Minimal valid 1x1 transparent PNG.
    final samplePng = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LivePreviewOverlay(
            isVideoLive: false,
            status: const StreamStatus(phase: StreamPhase.streaming),
            memoryPreviewBytes: samplePng,
            onEditCamera: () {},
            onReconnect: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    expect(find.text('PREVIEW • MEMUAT LIVE'), findsOneWidget);
    expect(find.text('Menyiapkan tampilan live...'), findsOneWidget);

    final opacityBefore =
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
    expect(opacityBefore.opacity, 1.0);

    final ignoreBefore = tester.widget<IgnorePointer>(
      find.ancestor(
        of: find.byType(AnimatedOpacity),
        matching: find.byType(IgnorePointer),
      ).first,
    );
    expect(ignoreBefore.ignoring, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LivePreviewOverlay(
            isVideoLive: true,
            status: const StreamStatus(phase: StreamPhase.streaming),
            memoryPreviewBytes: samplePng,
            onEditCamera: () {},
            onReconnect: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final opacityAfter =
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
    expect(opacityAfter.opacity, 0.0);

    final ignoreAfter = tester.widget<IgnorePointer>(
      find.ancestor(
        of: find.byType(AnimatedOpacity),
        matching: find.byType(IgnorePointer),
      ).first,
    );
    expect(ignoreAfter.ignoring, isTrue);
  });

  testWidgets('LivePreviewOverlay shows Atur Password button on authError', (tester) async {
    bool editTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LivePreviewOverlay(
            isVideoLive: false,
            status: const StreamStatus(
              phase: StreamPhase.authError,
              message: 'Password kamera salah',
            ),
            onEditCamera: () => editTapped = true,
            onReconnect: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Password kamera salah'), findsOneWidget);
    expect(find.text('Atur Password'), findsOneWidget);
    await tester.tap(find.text('Atur Password'));
    expect(editTapped, isTrue);
  });
}

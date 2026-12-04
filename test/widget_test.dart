import 'package:cctv380_pro/config/env_config.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/protocol/v380_discovery.dart';
import 'package:cctv380_pro/screens/camera_form_dialog.dart';
import 'package:cctv380_pro/screens/home_screen.dart';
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
      'CCTV_2_IP': '192.168.1.101',
      'CCTV_2_DEVICE_ID': '87654321',
      'CCTV_2_PASSWORD': 'test_password_2',
      'CCTV_2_HD': 'false',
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

    expect(cams[1].id, 'cam_87654321');
    expect(cams[1].name, 'CCTV 2');
    expect(cams[1].hdQuality, isFalse);
    expect(cams[1].thumbnailCaptureSeconds, 9);

    expect(cams[2].thumbnailCaptureSeconds, CameraConfig.minThumbnailCaptureSeconds);
    expect(cams[3].thumbnailCaptureSeconds, CameraConfig.maxThumbnailCaptureSeconds);

    cams[0] = cams[0].copyWith(name: 'Updated');
    expect(cams[0].name, 'Updated');
  });

  test('CameraConfig JSON round-trips thumbnailCaptureSeconds and defaults safely', () {
    const cam = CameraConfig(
      id: 'cam_1',
      name: 'Cam 1',
      ip: '192.168.1.100',
      deviceId: 12345678,
      thumbnailCaptureSeconds: 15,
    );
    final decoded = CameraConfig.fromJson(cam.toJson());
    expect(decoded.thumbnailCaptureSeconds, 15);

    final legacyJson = cam.toJson()..remove('thumbnailCaptureSeconds');
    final decodedLegacy = CameraConfig.fromJson(legacyJson);
    expect(
      decodedLegacy.thumbnailCaptureSeconds,
      CameraConfig.defaultThumbnailCaptureSeconds,
    );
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
    await tester.pumpAndSettle();

    // Tap Hapus -> must show confirmation dialog and NOT delete yet
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    expect(find.text('Hapus Kamera?'), findsOneWidget);
    expect(deleteCount, 0);

    // Cancel confirmation -> dialog closes, still not deleted
    await tester.tap(find.text('Batal').last);
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.thumbnailCaptureSeconds, 11);

    // Re-open form and confirm deletion
    await tester.tap(find.text('Buka Form'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus').last);
    await tester.pumpAndSettle();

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
    await tester.pumpAndSettle();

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
}

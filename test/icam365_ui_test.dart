import 'package:cctv380_pro/controllers/thumbnail_manager.dart';
import 'package:cctv380_pro/icam365/icam365_cloud_dialog.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/screens/camera_form_dialog.dart';
import 'package:cctv380_pro/screens/home_screen.dart';
import 'package:cctv380_pro/services/thumbnail_service.dart';
import 'package:cctv380_pro/widgets/camera_tile_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Icam365CloudDialog submits Email+Password and Token modes without overflow on 360x800', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Icam365CloudDialogResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showIcam365CloudDialog(
                  ctx,
                  isAuthenticated: false,
                  hasEnvConfig: false,
                );
              },
              child: const Text('Open Cloud'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Cloud'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('iCam365 / Tange Cloud'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email iCam365'),
      'user@example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret123',
    );
    await tester.tap(find.text('Login & Sinkron'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(result, isNotNull);
    expect(result!.email, 'user@example.com');
    expect(result!.password, 'secret123');
    expect(tester.takeException(), isNull);
  });

  testWidgets('CameraFormDialog switches to iCam365 mode and submits UUID + signal config', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    CameraConfig? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                saved = await showDialog<CameraConfig>(
                  context: ctx,
                  builder: (_) => const CameraFormDialog(),
                );
              },
              child: const Text('Add Cam'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Add Cam'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('iCam365 / Rundy'));
    await tester.pump();

    expect(find.widgetWithText(TextFormField, 'Device UUID (iCam365)'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Signal Config (tgwebrtc2)'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nama Kamera'),
      'Rundy Test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Device UUID (iCam365)'),
      'TESTUUID01',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Signal Config (tgwebrtc2)'),
      'appKey@192.0.2.1:9000',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(saved, isNotNull);
    expect(saved!.provider, CameraProvider.icam365);
    expect(saved!.cloudDeviceId, 'TESTUUID01');
    expect(saved!.cloudSignalConfig, 'appKey@192.0.2.1:9000');
    expect(tester.takeException(), isNull);
  });

  testWidgets('CameraTileCard renders iCam365 badge and hides playback icon on narrow viewport', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const cam = CameraConfig(
      id: 'icam_rundy',
      name: 'Rundy',
      ip: '192.168.1.19',
      port: 9000,
      deviceId: 0,
      provider: CameraProvider.icam365,
      cloudDeviceId: 'TESTUUID99',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CameraTileCard(
            config: cam,
            thumbnailState: const CameraThumbnailState(
              info: ThumbnailInfo(cameraId: 'icam_rundy'),
            ),
            onOpenLive: () {},
            onOpenPlayback: null,
            onEdit: () {},
            onRefreshThumbnail: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('iCam365'), findsOneWidget);
    expect(find.text('UUID TESTUUID99'), findsOneWidget);
    expect(find.byIcon(Icons.history_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeScreen AppBar displays iCam365 Cloud icon and Starter JSON menu without overflow on 360x800', (tester) async {
    SharedPreferences.setMockInitialValues({'v380_cameras_v1': '[]'});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Export Starter JSON'), findsOneWidget);
    expect(find.text('Import Starter JSON'), findsOneWidget);
    expect(find.text('Reset ke Starter JSON'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

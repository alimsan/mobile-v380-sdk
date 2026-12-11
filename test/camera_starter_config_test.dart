import 'dart:convert';
import 'package:cctv380_pro/config/camera_starter_config.dart';
import 'package:cctv380_pro/config/env_config.dart';
import 'package:cctv380_pro/controllers/camera_list_controller.dart';
import 'package:cctv380_pro/icam365/icam365_cloud_client.dart';
import 'package:cctv380_pro/icam365/icam365_crypto.dart';
import 'package:cctv380_pro/icam365/icam365_models.dart';
import 'package:cctv380_pro/icam365/icam365_session_storage.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeIcamCloudClient extends Icam365CloudClient {
  @override
  Future<Icam365CloudSession> login({
    required String email,
    required String password,
  }) async {
    return Icam365CloudSession(
      userId: 1001,
      email: email,
      token: 'fake_jwt_token',
      updatedAt: DateTime(2026, 12, 11),
    );
  }

  @override
  Future<List<Icam365CloudDevice>> fetchDevices({required String token}) async {
    return [
      Icam365CloudDevice(
        id: 1,
        uuid: 'TESTUUID1234',
        name: 'Rundy Cam',
        password: 'devSecretFromCloud',
        tgwebrtc2: Icam365Crypto.encodeObfuscatedBase64('appX@192.0.2.5:9000'),
        imagePath: 'https://example.com/cover.jpg',
        isOnline: true,
      ),
    ];
  }

  @override
  Future<({String password, String tgwebrtc2})?> fetchDeviceConnection({
    required String token,
    required String deviceUuid,
  }) async {
    return (
      password: 'freshDevPassword',
      tgwebrtc2: Icam365Crypto.encodeObfuscatedBase64('appX@192.0.2.6:9000'),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('assets/cameras_starter.json loads cleanly with Rundy LAN preset and no secrets', () async {
    final raw = await rootBundle.loadString('assets/cameras_starter.json');
    final starter = CameraStarterConfig.fromJsonString(raw);
    expect(starter.entries.length, greaterThanOrEqualTo(1));

    final hint = starter.findNetworkHint(name: 'Rundy');
    expect(hint, isNotNull);
    expect(hint!.provider, CameraProvider.icam365);
    expect(hint.ip, '192.168.1.19');
    expect(hint.password, isEmpty);
    expect(hint.cloudSignalConfig, isEmpty);
    // Template with enabled=false shouldn't spawn unusable tile automatically
    expect(starter.usableCameras, isEmpty);
  });

  test('CameraStarterConfig export redacts secrets by default and parseCamerasInput supports array & object', () {
    const cams = [
      CameraConfig(
        id: 'icam_1',
        name: 'Rundy',
        ip: '192.168.1.19',
        port: 9000,
        deviceId: 0,
        password: 'top_secret_password',
        provider: CameraProvider.icam365,
        cloudDeviceId: 'TESTUUID1',
        cloudSignalConfig: 'SECRET_SIGNAL',
      ),
    ];

    final exported = CameraStarterConfig.exportJson(cams);
    expect(exported.contains('top_secret_password'), isFalse);
    expect(exported.contains('SECRET_SIGNAL'), isFalse);
    final decoded = jsonDecode(exported) as Map<String, dynamic>;
    expect(decoded['cameras'], isList);

    final parsedArray = CameraStarterConfig.parseCamerasInput(
      jsonEncode([
        {
          'name': 'Rundy',
          'provider': 'icam365',
          'ip': '192.168.1.19',
          'cloudDeviceId': 'UUID99',
        }
      ]),
    );
    expect(parsedArray.length, 1);
    expect(parsedArray[0].provider, CameraProvider.icam365);
    expect(parsedArray[0].cloudDeviceId, 'UUID99');
  });

  test('EnvConfig parses ICAM365 cloud config and icam365 camera slot', () {
    final icamEnv = EnvConfig.icam365Config({
      'ICAM365_EMAIL': 'user@example.com',
      'ICAM365_PASSWORD': 'pw',
      'ICAM365_TOKEN': 'tok123',
    });
    expect(icamEnv.email, 'user@example.com');
    expect(icamEnv.hasCredentials, isTrue);
    expect(icamEnv.hasToken, isTrue);

    final cams = EnvConfig.camerasFromMap({
      'CCTV_1_PROVIDER': 'icam365',
      'CCTV_1_NAME': 'Rundy',
      'CCTV_1_IP': '192.168.1.19',
      'CCTV_1_CLOUD_ID': 'TESTUUID',
      'CCTV_1_PASSWORD': 'pw',
      'CCTV_1_SIGNAL_CONFIG': 'abc',
    });
    expect(cams.length, 1);
    expect(cams[0].provider, CameraProvider.icam365);
    expect(cams[0].port, 9000);
    expect(cams[0].cloudDeviceId, 'TESTUUID');
  });

  test('Icam365SessionStorage saves, loads, and clears session', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = Icam365SessionStorage();
    expect(await storage.loadSession(), isNull);

    const session = Icam365CloudSession(
      userId: 42,
      email: 'user@example.com',
      token: 'jwt_test_token',
    );
    await storage.saveSession(session);
    final loaded = await storage.loadSession();
    expect(loaded, isNotNull);
    expect(loaded!.userId, 42);
    expect(loaded.email, 'user@example.com');
    expect(loaded.token, 'jwt_test_token');

    await storage.clearSession();
    expect(await storage.loadSession(), isNull);
  });

  test('CameraListController loginIcam365 syncs and merges LAN hint from starter JSON', () async {
    SharedPreferences.setMockInitialValues({'v380_cameras_v1': '[]'});
    final controller = CameraListController(cloudClient: _FakeIcamCloudClient());
    await controller.init(autoSyncFromEnv: false);

    final err = await controller.loginIcam365('user@example.com', 'pass123');
    expect(err, isNull);
    expect(controller.isIcamCloudAuthenticated, isTrue);
    expect(controller.cameras.length, 1);

    final synced = controller.cameras[0];
    expect(synced.provider, CameraProvider.icam365);
    expect(synced.cloudDeviceId, 'TESTUUID1234');
    expect(synced.password, 'freshDevPassword');
    expect(synced.ip, '192.168.1.19'); // attached from starter preset
  });

  test('Icam365CloudClient.refreshDeviceCredentials falls back to auto re-login when token expires', () async {
    final fake = _FakeCloudRefreshClient();

    // 1. Direct token works when !forceRelogin
    final direct = await fake.refreshDeviceCredentials(
      deviceUuid: 'DEV_A',
      currentSession: const Icam365CloudSession(
        email: 'user@example.com',
        token: 'valid_token',
        accountPassword: 'acc_password',
      ),
    );
    expect(direct, isNotNull);
    expect(direct!.password, 'pwd_from_token');
    expect(direct.session, isNull);
    expect(fake.loginCalls, 0);

    // 2. Expired token -> automatic re-login + fresh device password
    final relogged = await fake.refreshDeviceCredentials(
      deviceUuid: 'DEV_A',
      currentSession: const Icam365CloudSession(
        email: 'user@example.com',
        token: 'expired_token',
        accountPassword: 'acc_password',
      ),
    );
    expect(relogged, isNotNull);
    expect(relogged!.password, 'pwd_after_relogin');
    expect(relogged.session?.token, 'new_jwt_token');
    expect(relogged.session?.accountPassword, 'acc_password');
    expect(fake.loginCalls, 1);
  });
}

class _FakeCloudRefreshClient extends Icam365CloudClient {
  int loginCalls = 0;

  @override
  Future<Icam365CloudSession> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    return Icam365CloudSession(
      userId: 99,
      email: email,
      token: 'new_jwt_token',
      accountPassword: password,
    );
  }

  @override
  Future<({String password, String tgwebrtc2})?> fetchDeviceConnection({
    required String token,
    required String deviceUuid,
  }) async {
    if (token == 'expired_token') {
      throw const Icam365CloudException('token expired', isAuthError: true);
    }
    if (token == 'new_jwt_token') {
      return (password: 'pwd_after_relogin', tgwebrtc2: 'sig_after_relogin');
    }
    return (password: 'pwd_from_token', tgwebrtc2: 'sig_from_token');
  }
}

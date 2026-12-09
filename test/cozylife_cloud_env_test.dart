import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cctv380_pro/smart_socket/controllers/socket_controller.dart';
import 'package:cctv380_pro/smart_socket/models/cloud_models.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_cloud_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_cloud_tcp_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_env_service.dart';
import 'package:cctv380_pro/smart_socket/services/lan_scanner_service.dart';
import 'package:cctv380_pro/smart_socket/services/socket_storage_service.dart';

class _OfflineLocalClient implements CozyLifeClientBase {
  _OfflineLocalClient({this.delay = Duration.zero});

  final Duration delay;
  int fetchInfoCalls = 0;
  int probeCalls = 0;

  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    fetchInfoCalls++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    throw const CozyLifeClientException('Jaringan lokal tidak terjangkau');
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    probeCalls++;
    return null;
  }

  @override
  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    throw const CozyLifeClientException('Jaringan lokal tidak terjangkau');
  }

  @override
  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    throw const CozyLifeClientException('Jaringan lokal tidak terjangkau');
  }
}

class _FakeCloudClient implements CozyLifeCloudClientBase {
  int loginCalls = 0;

  @override
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    String countryCode = '360',
    String imei = '5a6863c0cd61a22e',
  }) async {
    loginCalls++;
    return CloudAuthSession(
      uid: 1001,
      token: 'mock_cloud_token',
      email: email,
      nickname: 'TestUser',
      tcpHost: 'dohome.doiting.com',
      tcpPort: 8899,
    );
  }

  @override
  Future<List<CloudDeviceSummary>> fetchDeviceList(String token) async {
    return const [
      CloudDeviceSummary(
        deviceId: '786768900050c2cef79f',
        deviceName: 'Socket Air',
        productId: '2MWESf',
        modelName: 'Metering Socket',
        isOnline: true,
        firmwareVersion: '1.0.2',
        deviceKey: 'dummy_key_1',
        cloudIp: '50.116.19.128',
        cloudPort: 8897,
      ),
      CloudDeviceSummary(
        deviceId: '786769420050c27190d4',
        deviceName: 'Polytron AC',
        productId: '2MWESf',
        modelName: 'Metering Socket',
        isOnline: true,
        firmwareVersion: '1.0.2',
        deviceKey: 'dummy_key_2',
        cloudIp: '50.116.19.128',
        cloudPort: 8897,
      ),
    ];
  }

  @override
  Future<DeviceEnergyStats> fetchDeviceStats({
    required String token,
    required String deviceId,
    int offsetHours = 8,
  }) async {
    return DeviceEnergyStats.fromJson({
      'today': 909,
      'yesterday': 8383,
      'month': 59172,
      '5weeks': {'2026-12-07': 16665},
      '7days': {'2026-12-08': 8383, '2026-12-09': 909},
      '3months': {'2026-12': 59172},
      'todaySwitch': {'count': 2, 'info': []},
    });
  }

  @override
  Future<List<DpidLogEntry>> fetchSwitchLogs({
    required String token,
    required String deviceId,
    int page = 1,
    int pageCount = 5,
  }) async {
    return const [
      DpidLogEntry(sn: 1796633752883, dpid: 1, value: 255),
    ];
  }
}

class _FakeCloudTcpClient implements CozyLifeCloudTcpClientBase {
  final Map<String, bool> switchStates = {
    '786768900050c2cef79f': true,
    '786769420050c27190d4': false,
  };
  int queryCalls = 0;
  int batchQueryCalls = 0;
  int setCalls = 0;

  @override
  Future<CozyLifeSocketState> queryDeviceState({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    queryCalls++;
    final isOn = switchStates[deviceId] ?? false;
    return CozyLifeSocketState(
      isOn: isOn,
      powerWatts: isOn ? 247 : 0,
      voltageVolts: 220,
      currentMa: isOn ? 1120 : 0,
      energyWh: 909,
    );
  }

  @override
  Future<Map<String, CozyLifeSocketState>> queryDevicesOnRelay({
    required String host,
    required int port,
    required List<CloudRelayDeviceTarget> targets,
    String? token,
    Duration? timeout,
  }) async {
    batchQueryCalls++;
    final out = <String, CozyLifeSocketState>{};
    for (final t in targets) {
      out[t.deviceId] = await queryDeviceState(
        host: host,
        port: port,
        deviceId: t.deviceId,
        deviceKey: t.deviceKey,
        token: token,
        includeMetering: t.includeMetering,
        timeout: timeout,
      );
    }
    return out;
  }

  @override
  Future<CozyLifeSocketState> setDeviceSwitch({
    required String host,
    required int port,
    required String deviceId,
    required String deviceKey,
    required bool turnOn,
    String? token,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    setCalls++;
    switchStates[deviceId] = turnOn;
    return queryDeviceState(
      host: host,
      port: port,
      deviceId: deviceId,
      deviceKey: deviceKey,
      token: token,
      includeMetering: includeMetering,
      timeout: timeout,
    );
  }
}

class _FakeEnvBundle extends CachingAssetBundle {
  _FakeEnvBundle(this.content);

  final String content;

  @override
  Future<ByteData> load(String key) async {
    throw Exception('Not used');
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (key == '.env') return content;
    throw Exception('Asset $key not found');
  }
}

class _TestEnvService extends CozyLifeEnvConfigService {
  _TestEnvService(this.bundle);

  final AssetBundle bundle;

  @override
  Future<CozyLifeEnvConfig> load({
    AssetBundle? bundle,
    String assetPath = CozyLifeEnvConfigService.defaultAssetPath,
  }) {
    return super.load(bundle: this.bundle, assetPath: assetPath);
  }
}

void main() {
  group('CozyLifeEnvConfigService', () {
    test('parses .env.example safely and supports quotes/comments', () {
      final exampleRaw = File('.env.example').readAsStringSync();
      final parsed = CozyLifeEnvConfigService.parseDotEnv(exampleRaw);
      expect(parsed['COZYLIFE_API_BASE_URL'], 'https://api-us.doiting.com');
      expect(parsed['COZYLIFE_COUNTRY_CODE'], '360');
      expect(parsed['COZYLIFE_OFFSET_HOURS'], '8');

      final quoted = CozyLifeEnvConfigService.parseDotEnv('''
# Comment
COZYLIFE_EMAIL="demo@example.com"
export COZYLIFE_PASSWORD='secret_value'
''');
      expect(quoted['COZYLIFE_EMAIL'], 'demo@example.com');
      expect(quoted['COZYLIFE_PASSWORD'], 'secret_value');
    });
  });

  group('Cloud models & app/stat/device conversion', () {
    test('DeviceEnergyStats converts raw Wh values to kWh accurately', () {
      final stats = DeviceEnergyStats.fromJson({
        'today': 909,
        'yesterday': 8383,
        'month': 59172,
        '5weeks': {'2026-11-09': 49087},
        '7days': {'2026-12-08': 8383},
        '3months': {'2026-12': 59172},
        'todaySwitch': {'count': 3, 'info': []},
      });

      expect(stats.todayKwh, closeTo(0.909, 0.0001));
      expect(stats.yesterdayKwh, closeTo(8.383, 0.0001));
      expect(stats.monthKwh, closeTo(59.172, 0.0001));
      expect(stats.weekly5WeeksKwh['2026-11-09'], closeTo(49.087, 0.0001));
      expect(stats.todaySwitchCount, 3);
    });

    test('DpidLogEntry interprets 255 and 1 as ON and 0 as OFF', () {
      expect(
        DpidLogEntry.fromJson({'sn': 1796633752883, 'dpid': 1, 'value': 255})
            .isSwitchOn,
        isTrue,
      );
      expect(
        DpidLogEntry.fromJson({'sn': 1796633752883, 'dpid': 1, 'value': 0})
            .isSwitchOn,
        isFalse,
      );
    });
  });

  group('SocketController cellular Cloud fallback', () {
    test('falls back to Cloud automatically on cellular and toggles via Cloud TCP',
        () async {
      SharedPreferences.setMockInitialValues({});
      final localClient = _OfflineLocalClient();
      final cloudClient = _FakeCloudClient();
      final cloudTcpClient = _FakeCloudTcpClient();
      final envBundle = _FakeEnvBundle('''
COZYLIFE_API_BASE_URL=https://api-us.doiting.com
COZYLIFE_EMAIL=demo@example.com
COZYLIFE_PASSWORD=demo_pass
COZYLIFE_OFFSET_HOURS=8
''');

      final controller = SocketController(
        client: localClient,
        scanner: LanScannerService(client: localClient),
        storage: SocketStorageService(),
        cloudClient: cloudClient,
        cloudTcpClient: cloudTcpClient,
        envService: _TestEnvService(envBundle),
      );

      await controller.initialize(startTimer: false);

      expect(cloudClient.loginCalls, 1);
      expect(controller.isCloudAuthenticated, isTrue);
      expect(cloudTcpClient.batchQueryCalls, 1);
      expect(cloudTcpClient.queryCalls, greaterThanOrEqualTo(2));
      // Tidak membuang waktu scan LAN 254 IP saat semua offline & Cloud siap
      expect(localClient.probeCalls, 0);

      // Background auto-refresh di mode Auto saat sudah di Cloud tidak boleh probe LAN lagi
      final fetchCallsBeforeSilent = localClient.fetchInfoCalls;
      await controller.refreshAll(silent: true);
      expect(localClient.fetchInfoCalls, fetchCallsBeforeSilent);
      expect(cloudTcpClient.batchQueryCalls, 2);

      final air = controller.sockets.firstWhere(
        (s) => s.did == '786768900050c2cef79f',
      );
      expect(air.dataSource, 'cloud');
      expect(air.isOnline, isTrue);
      expect(air.isOn, isTrue);
      expect(air.powerWatts, 247);
      expect(air.voltageVolts, 220);
      expect(air.currentMa, 1120);
      expect(air.energyStats?.todayKwh, closeTo(0.909, 0.0001));
      expect(air.energyStats?.monthKwh, closeTo(59.172, 0.0001));

      // Toggle OFF lewat Cloud TCP Relay
      final offErr = await controller.toggleSocket(air.id);
      expect(offErr, isNull);
      expect(cloudTcpClient.setCalls, 1);
      final airAfterOff = controller.sockets.firstWhere((s) => s.id == air.id);
      expect(airAfterOff.isOn, isFalse);
      expect(airAfterOff.powerWatts, 0);

      // Pindah ke mode cloudOnly dan toggle ON kembali
      controller.setConnectionMode(SocketConnectionMode.cloudOnly);
      final onErr = await controller.toggleSocket(air.id);
      expect(onErr, isNull);
      expect(cloudTcpClient.setCalls, 2);
      final airAfterOn = controller.sockets.firstWhere((s) => s.id == air.id);
      expect(airAfterOn.isOn, isTrue);
      expect(airAfterOn.powerWatts, 247);

      final statsRes = await controller.fetchSocketEnergyStats(air.id);
      expect(statsRes.error, isNull);
      expect(statsRes.stats?.yesterdayKwh, closeTo(8.383, 0.0001));
      expect(statsRes.logs.length, 1);

      controller.dispose();
    });

    test('switching to cloudOnly mid-local-timeout is not overwritten',
        () async {
      SharedPreferences.setMockInitialValues({});
      final slowLocalClient = _OfflineLocalClient(
        delay: const Duration(milliseconds: 120),
      );
      final cloudClient = _FakeCloudClient();
      final cloudTcpClient = _FakeCloudTcpClient();
      final envBundle = _FakeEnvBundle('''
COZYLIFE_API_BASE_URL=https://api-us.doiting.com
COZYLIFE_EMAIL=demo@example.com
COZYLIFE_PASSWORD=demo_pass
''');

      final controller = SocketController(
        client: slowLocalClient,
        scanner: LanScannerService(client: slowLocalClient),
        storage: SocketStorageService(),
        cloudClient: cloudClient,
        cloudTcpClient: cloudTcpClient,
        envService: _TestEnvService(envBundle),
      );

      // Mulai initialize (yang memicu local timeout 120ms), lalu segera pindah ke cloudOnly.
      final initFuture = controller.initialize(startTimer: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.setConnectionMode(SocketConnectionMode.cloudOnly);
      await initFuture;
      await Future<void>.delayed(const Duration(milliseconds: 160));

      final air = controller.sockets.firstWhere(
        (s) => s.did == '786768900050c2cef79f',
      );
      expect(air.isOnline, isTrue);
      expect(air.dataSource, 'cloud');
      expect(air.powerWatts, 247);

      controller.dispose();
    });
  });
}

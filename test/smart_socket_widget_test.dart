import 'package:cctv380_pro/screens/main_shell_screen.dart';
import 'package:cctv380_pro/smart_socket/controllers/socket_controller.dart';
import 'package:cctv380_pro/smart_socket/screens/smart_socket_screen.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';
import 'package:cctv380_pro/smart_socket/services/lan_scanner_service.dart';
import 'package:cctv380_pro/smart_socket/services/socket_storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCozyLifeClient implements CozyLifeClientBase {
  final Map<String, bool> switchStates = {
    '192.168.1.3': true,
    '192.168.1.4': true,
    '192.168.1.5': false,
    '192.168.1.2': true,
  };

  final Map<String, int> powerMap = {
    '192.168.1.3': 50,
    '192.168.1.4': 60,
    '192.168.1.5': 0,
    '192.168.1.2': 80,
  };

  final Map<String, ({String did, String mac})> identityMap = {
    '192.168.1.3': (did: '786768900050c2cef79f', mac: '0050c2cef79f'),
    '192.168.1.4': (did: '793865490050c26d50d7', mac: '0050c26d50d7'),
    '192.168.1.5': (did: '786769420050c27190d4', mac: '0050c27190d4'),
    '192.168.1.2': (did: '793866100050c2a68cc8', mac: '0050c2a68cc8'),
  };

  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    final identity = identityMap[ip];
    if (identity == null) {
      throw CozyLifeClientException('Offline: $ip');
    }
    return CozyLifeDeviceInfo(
      did: identity.did,
      dtp: '02',
      pid: '2MWESf',
      mac: identity.mac,
      ip: ip,
      rssi: -45,
      sv: '1.0.2',
    );
  }

  @override
  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    final isOn = switchStates[ip] ?? false;
    final power = isOn ? (powerMap[ip] ?? 25) : 0;
    return CozyLifeSocketState(
      isOn: isOn,
      powerWatts: power,
      voltageVolts: 225,
      currentMa: isOn ? 230 : 0,
      energyWh: 50,
    );
  }

  @override
  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    switchStates[ip] = turnOn;
    return queryState(ip, port: port, includeMetering: includeMetering);
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return null;
  }
}

void main() {
  testWidgets(
      'SmartSocketScreen menampilkan 4 socket starter, total daya, dan toggle',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeClient = _FakeCozyLifeClient();
    final controller = SocketController(
      client: fakeClient,
      scanner: LanScannerService(client: fakeClient),
      storage: SocketStorageService(),
    );
    await tester.runAsync(() => controller.initialize(startTimer: false));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        home: SmartSocketScreen(controller: controller),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Socket Air'), findsOneWidget);
    expect(find.text('Socket 2'), findsOneWidget);
    expect(find.text('Polytron AC'), findsOneWidget);
    expect(find.text('Socket PC'), findsOneWidget);

    // 3 nyala (50W + 60W + 80W = 190W)
    expect(find.text('3 / 4'), findsOneWidget);
    expect(find.text('190 W'), findsOneWidget);

    // Toggle Socket Air (dari ON ke OFF)
    await tester.tap(find.byKey(const ValueKey('power_btn_786768900050c2cef79f')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(fakeClient.switchStates['192.168.1.3'], isFalse);
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.text('140 W'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets(
      'MainShellScreen berpindah antara tab CCTV dan Smart Socket tanpa overflow di 360x800',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'v380_cameras_v1': '[]'});
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeClient = _FakeCozyLifeClient();
    final controller = SocketController(
      client: fakeClient,
      scanner: LanScannerService(client: fakeClient),
      storage: SocketStorageService(),
    );
    await tester.runAsync(() => controller.initialize(startTimer: false));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        home: MainShellScreen(socketController: controller),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tester.takeException(), isNull);
    expect(find.text('CCTV380 Local'), findsOneWidget);

    // Pindah ke tab Smart Socket lewat NavigationBar
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Smart Socket'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(tester.takeException(), isNull);
    expect(find.text('Socket Air'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}

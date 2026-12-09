import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cctv380_pro/smart_socket/controllers/socket_controller.dart';
import 'package:cctv380_pro/smart_socket/models/smart_socket.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';
import 'package:cctv380_pro/smart_socket/services/lan_scanner_service.dart';
import 'package:cctv380_pro/smart_socket/services/socket_storage_service.dart';

class _RelocationMockClient implements CozyLifeClientBase {
  _RelocationMockClient(this.devicesByIp);

  /// Peta IP aktif saat ini ke metadata & status perangkat.
  final Map<String, ({String did, String mac, bool isOn, int power})>
      devicesByIp;
  final List<String> probedIps = [];

  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    final dev = devicesByIp[ip];
    if (dev == null) {
      throw CozyLifeClientException('Timeout ke $ip');
    }
    return CozyLifeDeviceInfo(
      did: dev.did,
      dtp: '02',
      pid: '2MWESf',
      mac: dev.mac,
      ip: ip,
      rssi: -38,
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
    final dev = devicesByIp[ip];
    if (dev == null) {
      throw CozyLifeClientException('Timeout ke $ip');
    }
    return CozyLifeSocketState(
      isOn: dev.isOn,
      powerWatts: dev.isOn ? dev.power : 0,
      voltageVolts: 220,
      currentMa: dev.isOn ? 300 : 0,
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
    final dev = devicesByIp[ip];
    if (dev == null) {
      throw CozyLifeClientException('Offline $ip');
    }
    devicesByIp[ip] = (
      did: dev.did,
      mac: dev.mac,
      isOn: turnOn,
      power: dev.power,
    );
    return queryState(ip);
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    probedIps.add(ip);
    final dev = devicesByIp[ip];
    if (dev == null) return null;
    return CozyLifeProbeResult(
      ip: ip,
      port: port,
      info: await fetchInfo(ip, port: port, timeout: timeout),
      state: await queryState(ip, port: port, timeout: timeout),
    );
  }
}

class _FixedSubnetScanner extends LanScannerService {
  _FixedSubnetScanner({required super.client});

  @override
  Future<String> detectLocalSubnetPrefix() async => '192.168.1';
}

void main() {
  test('auto-relocates offline sockets by MAC after power outage and exits early',
      () async {
    // Simulasi kondisi sebelum mati lampu: Polytron AC di .6, Socket PC di .9
    final initialSaved = [
      const SmartSocket(
        id: '786768900050c2cef79f',
        name: 'Socket Air',
        ip: '192.168.1.3',
        mac: '0050c2cef79f',
        did: '786768900050c2cef79f',
        pid: '2MWESf',
      ),
      const SmartSocket(
        id: '793865490050c26d50d7',
        name: 'Socket 2',
        ip: '192.168.1.4',
        mac: '0050c26d50d7',
        did: '793865490050c26d50d7',
        pid: '2MWESf',
      ),
      const SmartSocket(
        id: '786769420050c27190d4',
        name: 'Polytron AC',
        ip: '192.168.1.6',
        mac: '0050c27190d4',
        did: '786769420050c27190d4',
        pid: '2MWESf',
      ),
      const SmartSocket(
        id: '793866100050c2a68cc8',
        name: 'Socket PC',
        ip: '192.168.1.9',
        mac: '0050c2a68cc8',
        did: '793866100050c2a68cc8',
        pid: '2MWESf',
      ),
    ];

    SharedPreferences.setMockInitialValues({
      SocketStorageService.storageKey:
          jsonEncode(initialSaved.map((s) => s.toJson()).toList()),
    });

    // Simulasi kondisi sesudah mati lampu: Polytron AC pindah ke .5, Socket PC pindah ke .2
    final client = _RelocationMockClient({
      '192.168.1.3': (
        did: '786768900050c2cef79f',
        mac: '0050c2cef79f',
        isOn: true,
        power: 45,
      ),
      '192.168.1.4': (
        did: '793865490050c26d50d7',
        mac: '0050c26d50d7',
        isOn: true,
        power: 48,
      ),
      '192.168.1.5': (
        did: '786769420050c27190d4',
        mac: '0050c27190d4',
        isOn: true,
        power: 380,
      ),
      '192.168.1.2': (
        did: '793866100050c2a68cc8',
        mac: '0050c2a68cc8',
        isOn: false,
        power: 0,
      ),
    });

    final controller = SocketController(
      client: client,
      scanner: _FixedSubnetScanner(client: client),
      storage: SocketStorageService(),
    );

    await controller.initialize(startTimer: false);

    final byId = {for (final s in controller.sockets) s.id: s};
    expect(byId['786769420050c27190d4']!.ip, '192.168.1.5');
    expect(byId['786769420050c27190d4']!.name, 'Polytron AC');
    expect(byId['786769420050c27190d4']!.isOnline, isTrue);
    expect(byId['786769420050c27190d4']!.powerWatts, 380);

    expect(byId['793866100050c2a68cc8']!.ip, '192.168.1.2');
    expect(byId['793866100050c2a68cc8']!.name, 'Socket PC');
    expect(byId['793866100050c2a68cc8']!.isOnline, isTrue);

    // Pastikan berhenti lebih awal (tidak scan sampai .200) dan melewatkan IP yang sudah online
    expect(client.probedIps.contains('192.168.1.200'), isFalse);
    expect(client.probedIps.contains('192.168.1.3'), isFalse);
    expect(client.probedIps.contains('192.168.1.4'), isFalse);

    controller.dispose();
  });

  test('protects against IP swap between two sockets using MAC/DID verification',
      () async {
    final swappedSaved = [
      const SmartSocket(
        id: '786768900050c2cef79f',
        name: 'Socket Air',
        ip: '192.168.1.3',
        mac: '0050c2cef79f',
        did: '786768900050c2cef79f',
      ),
      const SmartSocket(
        id: '793866100050c2a68cc8',
        name: 'Socket PC',
        ip: '192.168.1.2',
        mac: '0050c2a68cc8',
        did: '793866100050c2a68cc8',
      ),
    ];

    SharedPreferences.setMockInitialValues({
      SocketStorageService.storageKey:
          jsonEncode(swappedSaved.map((s) => s.toJson()).toList()),
    });

    // IP tertukar: .2 sekarang dihuni Socket Air (MAC cef79f), .3 dihuni Socket PC (MAC a68cc8)
    final client = _RelocationMockClient({
      '192.168.1.2': (
        did: '786768900050c2cef79f',
        mac: '0050c2cef79f',
        isOn: true,
        power: 45,
      ),
      '192.168.1.3': (
        did: '793866100050c2a68cc8',
        mac: '0050c2a68cc8',
        isOn: false,
        power: 0,
      ),
    });

    final controller = SocketController(
      client: client,
      scanner: _FixedSubnetScanner(client: client),
      storage: SocketStorageService(),
    );

    await controller.initialize(startTimer: false);

    final byId = {for (final s in controller.sockets) s.id: s};
    expect(byId['786768900050c2cef79f']!.ip, '192.168.1.2');
    expect(byId['786768900050c2cef79f']!.name, 'Socket Air');
    expect(byId['786768900050c2cef79f']!.isOnline, isTrue);
    expect(byId['786768900050c2cef79f']!.isOn, isTrue);

    expect(byId['793866100050c2a68cc8']!.ip, '192.168.1.3');
    expect(byId['793866100050c2a68cc8']!.name, 'Socket PC');
    expect(byId['793866100050c2a68cc8']!.isOnline, isTrue);
    expect(byId['793866100050c2a68cc8']!.isOn, isFalse);

    controller.dispose();
  });
}

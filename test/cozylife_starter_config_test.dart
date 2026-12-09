import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cctv380_pro/smart_socket/controllers/socket_controller.dart';
import 'package:cctv380_pro/smart_socket/models/smart_socket.dart';
import 'package:cctv380_pro/smart_socket/models/smart_socket_starter_config.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';
import 'package:cctv380_pro/smart_socket/services/lan_scanner_service.dart';
import 'package:cctv380_pro/smart_socket/services/socket_storage_service.dart';

class _NoopClient implements CozyLifeClientBase {
  @override
  Future<CozyLifeDeviceInfo> fetchInfo(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return CozyLifeDeviceInfo(
      did: 'did_$ip',
      dtp: '02',
      pid: '2MWESf',
      mac: '0050c2000001',
      ip: ip,
    );
  }

  @override
  Future<CozyLifeProbeResult?> probeDevice(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    Duration? timeout,
  }) async {
    return null;
  }

  @override
  Future<CozyLifeSocketState> queryState(
    String ip, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    return const CozyLifeSocketState(isOn: false);
  }

  @override
  Future<CozyLifeSocketState> setSwitch(
    String ip,
    bool turnOn, {
    int port = CozyLifeProtocol.defaultPort,
    bool includeMetering = true,
    Duration? timeout,
  }) async {
    return CozyLifeSocketState(isOn: turnOn);
  }
}

void main() {
  group('SmartSocketStarterConfig', () {
    test('parses assets/smart_sockets_starter.json accurately', () {
      final raw = File('assets/smart_sockets_starter.json').readAsStringSync();
      final config = SmartSocketStarterConfig.fromJsonString(raw);

      expect(config.version, 1);
      expect(config.network.subnetPrefix, '192.168.1');
      expect(config.network.defaultPort, 5555);
      expect(config.network.autoRelocateByMac, isTrue);
      expect(config.protocol.vendor, 'CozyLife');
      expect(config.protocol.switchOnValue, 255);
      expect(config.sockets.length, 4);

      expect(config.sockets[0].name, 'Socket Air');
      expect(config.sockets[0].ip, '192.168.1.3');
      expect(config.sockets[0].formattedMac, '00:50:c2:ce:f7:9f');
      expect(config.sockets[0].pid, '2MWESf');
      expect(config.sockets[0].modelName, 'Metering Socket');
      expect(config.sockets[0].enabled, isTrue);
      expect(config.sockets[2].name, 'Polytron AC');
      expect(config.sockets[2].ip, '192.168.1.5');
      expect(config.sockets[3].name, 'Socket PC');
      expect(config.sockets[3].ip, '192.168.1.2');
    });

    test('round-trips toPrettyJson and SmartSocket.toJson/fromJson', () {
      final raw = File('assets/smart_sockets_starter.json').readAsStringSync();
      final original = SmartSocketStarterConfig.fromJsonString(raw);
      final encoded = original.toPrettyJson();
      final decoded = SmartSocketStarterConfig.fromJsonString(encoded);

      expect(decoded.sockets.length, original.sockets.length);
      for (var i = 0; i < original.sockets.length; i++) {
        expect(decoded.sockets[i].id, original.sockets[i].id);
        expect(decoded.sockets[i].ip, original.sockets[i].ip);
        expect(
          decoded.sockets[i].formattedMac,
          original.sockets[i].formattedMac,
        );
      }

      final singleJson = original.sockets.first.toJson();
      final reparsed = SmartSocket.fromJson(singleJson);
      expect(reparsed.ip, '192.168.1.3');
      expect(reparsed.formattedMac, '00:50:c2:ce:f7:9f');
    });

    test('parseSocketsInput supports object and bare array formats', () {
      final fromObj = SmartSocketStarterConfig.parseSocketsInput(
        '{"sockets":[{"name":"Lampu Teras","ip":"192.168.1.20"}]}',
      );
      expect(fromObj.length, 1);
      expect(fromObj.first.name, 'Lampu Teras');
      expect(fromObj.first.ip, '192.168.1.20');

      final fromList = SmartSocketStarterConfig.parseSocketsInput(
        '[{"name":"Pompa","ip":"192.168.1.21","port":5555}]',
      );
      expect(fromList.length, 1);
      expect(fromList.first.name, 'Pompa');
      expect(fromList.first.ip, '192.168.1.21');
    });

    test('SocketController exportStarterJson & importStarterJson work', () async {
      SharedPreferences.setMockInitialValues({});
      final client = _NoopClient();
      final controller = SocketController(
        client: client,
        scanner: LanScannerService(client: client),
        storage: SocketStorageService(),
      );
      await controller.initialize(startTimer: false);

      final exported = controller.exportStarterJson();
      final exportedConfig = SmartSocketStarterConfig.fromJsonString(exported);
      expect(exportedConfig.sockets.length, 4);

      final err = await controller.importStarterJson(
        '{"sockets":[{"name":"Kamar","ip":"192.168.1.50","mac":"00:50:c2:11:22:33"}]}',
      );
      expect(err, isNull);
      expect(controller.sockets.length, 1);
      expect(controller.sockets.first.name, 'Kamar');
      expect(controller.sockets.first.ip, '192.168.1.50');

      final invalidErr = await controller.importStarterJson('{"sockets":[]}');
      expect(invalidErr, isNotNull);

      controller.dispose();
    });
  });
}

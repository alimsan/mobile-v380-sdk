import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';

void main() {
  group('CozyLifeTcpClient with loopback mock server', () {
    late ServerSocket server;
    late int port;
    bool mockIsOn = true;
    bool injectUnsolicitedReport = false;

    setUp(() async {
      mockIsOn = true;
      injectUnsolicitedReport = false;
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;

      server.listen((clientSocket) {
        clientSocket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          final req = jsonDecode(line) as Map<String, dynamic>;
          final cmd = req['cmd'] as int;
          final sn = req['sn'] as String;

          if (sn.length > 13) {
            clientSocket.write(
              '${jsonEncode({
                'pv': 0,
                'cmd': cmd,
                'sn': sn,
                'msg': <String, dynamic>{},
                'res': 23,
              })}\r\n',
            );
            return;
          }

          if (cmd == 0) {
            clientSocket.write(
              '${jsonEncode({
                'pv': 0,
                'cmd': 0,
                'sn': sn,
                'msg': {
                  'did': '786768900050c2cef79f',
                  'dtp': '02',
                  'pid': '2MWESf',
                  'mac': '0050c2cef79f',
                  'ip': '127.0.0.1',
                  'rssi': -44,
                  'sv': '1.0.2',
                  'hv': '0.0.1',
                },
                'res': 0,
              })}\r\n',
            );
          } else if (cmd == 2) {
            clientSocket.write(
              '${jsonEncode({
                'pv': 0,
                'cmd': 2,
                'sn': sn,
                'msg': {
                  'attr': [1, 26, 27, 28, 29, 42],
                  'data': {
                    '1': mockIsOn ? 1 : 0,
                    '26': 52,
                    '27': mockIsOn ? 226 : 0,
                    '28': mockIsOn ? 49 : 0,
                    '29': 225,
                    '42': 7110,
                  },
                },
                'res': 0,
              })}\r\n',
            );
          } else if (cmd == 3) {
            final msg = req['msg'] as Map<String, dynamic>;
            final data = msg['data'] as Map<String, dynamic>;
            final val = (data['1'] as num).toInt();
            mockIsOn = val != 0;

            if (injectUnsolicitedReport) {
              clientSocket.write(
                '${jsonEncode({
                  'pv': 0,
                  'cmd': 10,
                  'sn': '9999999999999',
                  'msg': {
                    'attr': [1],
                    'data': {'1': mockIsOn ? 1 : 0},
                  },
                })}\r\n',
              );
            }

            clientSocket.write(
              '${jsonEncode({
                'pv': 0,
                'cmd': 3,
                'sn': sn,
                'msg': {
                  'attr': [1],
                  'data': {'1': val},
                },
                'res': 0,
              })}\r\n',
            );
          }
        });
      });
    });

    tearDown(() async {
      await server.close();
    });

    test('fetchInfo and queryState return device metadata and metering', () async {
      final client = CozyLifeTcpClient();
      final info = await client.fetchInfo('127.0.0.1', port: port);
      expect(info.did, '786768900050c2cef79f');
      expect(info.pid, '2MWESf');
      expect(info.rssi, -44);

      final state = await client.queryState('127.0.0.1', port: port);
      expect(state.isOn, isTrue);
      expect(state.powerWatts, 49);
      expect(state.voltageVolts, 225);
      expect(state.currentMa, 226);
    });

    test('setSwitch skips unsolicited cmd 10 report and toggles ON/OFF', () async {
      injectUnsolicitedReport = true;
      final client = CozyLifeTcpClient();

      final offState = await client.setSwitch('127.0.0.1', false, port: port);
      expect(offState.isOn, isFalse);
      expect(offState.powerWatts, 0);

      final onState = await client.setSwitch('127.0.0.1', true, port: port);
      expect(onState.isOn, isTrue);
      expect(onState.powerWatts, 49);
    });

    test('probeDevice returns CozyLifeProbeResult for valid device', () async {
      final client = CozyLifeTcpClient();
      final probe = await client.probeDevice('127.0.0.1', port: port);
      expect(probe, isNotNull);
      expect(probe!.info.mac, '0050c2cef79f');
      expect(probe.state?.powerWatts, 49);
    });
  });
}

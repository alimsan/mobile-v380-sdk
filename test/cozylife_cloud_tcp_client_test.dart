import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_cloud_tcp_client.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';

void main() {
  group('CozyLifeCloudRelayProtocol', () {
    test('builds auth, subscribe, and publish lines with CRLF', () {
      expect(
        CozyLifeCloudRelayProtocol.buildAuthLine('tok_123'),
        'cmd=auth&token=tok_123\r\n',
      );
      expect(
        CozyLifeCloudRelayProtocol.buildSubscribeLine(
          deviceId: 'dev_01',
          deviceKey: 'key_01',
        ),
        'cmd=subscribe&topic=device_dev_01&from=control&device_id=dev_01&device_key=key_01\r\n',
      );
      final pub = CozyLifeCloudRelayProtocol.buildPublishLine(
        deviceId: 'dev_01',
        deviceKey: 'key_01',
        jsonMessage: CozyLifeProtocol.buildSetSwitchFrame('1796803396121', true),
      );
      expect(
        pub,
        'cmd=publish&device_id=dev_01&topic=control_dev_01&device_key=key_01'
        '&message={"pv":0,"cmd":3,"sn":"1796803396121","msg":{"attr":[1],"data":{"1":255}}}\r\n',
      );
    });

    test('parses broker acks and device JSON responses accurately', () {
      final ack = CozyLifeCloudRelayProtocol.parseRelayLine(
        'cmd=publish&topic=control_dev_01&res=1&num=1',
      );
      expect(ack, isNotNull);
      expect(ack!.cmd, 'publish');
      expect(ack.topic, 'control_dev_01');
      expect(ack.res, 1);
      expect(ack.numSubscribers, 1);

      final devMsg = CozyLifeCloudRelayProtocol.parseRelayLine(
        'cmd=publish&device_id=dev_01&topic=device_dev_01&message={"cmd":2,"pv":0,"sn":"1796803908160","msg":{"attr":[1,26,27,28,29,42],"data":{"1":1,"26":417,"27":1120,"28":247,"29":214,"42":57605}},"res":0}',
      );
      expect(devMsg, isNotNull);
      expect(devMsg!.topic, 'device_dev_01');
      expect(devMsg.frame?.sn, '1796803908160');
      final state = devMsg.frame!.toSocketState();
      expect(state?.isOn, isTrue);
      expect(state?.powerWatts, 247);
      expect(state?.voltageVolts, 214);
      expect(state?.currentMa, 1120);
    });
  });

  group('CozyLifeCloudTcpClient with loopback relay server', () {
    late ServerSocket server;
    late int port;
    bool deviceIsOn = true;
    int brokerSubscribers = 1;
    bool injectUnsolicitedCmd10 = false;
    int acceptedConnections = 0;

    setUp(() async {
      deviceIsOn = true;
      brokerSubscribers = 1;
      injectUnsolicitedCmd10 = false;
      acceptedConnections = 0;
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;

      server.listen((socket) {
        acceptedConnections++;
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          final parsed = CozyLifeCloudRelayProtocol.parseRelayLine(line);
          if (parsed == null) return;

          if (parsed.cmd == 'subscribe') {
            socket.write(
              'cmd=subscribe&topic=${parsed.topic}&res=1\r\n',
            );
            return;
          }

          if (parsed.cmd == 'publish' && parsed.frame != null) {
            final did = parsed.deviceId ?? '';
            final req = parsed.frame!;
            socket.write(
              'cmd=publish&topic=control_$did&res=1&num=$brokerSubscribers\r\n',
            );
            if (brokerSubscribers == 0) return;

            if (req.cmd == CozyLifeProtocol.cmdQuery) {
              final payload = jsonEncode({
                'cmd': 2,
                'pv': 0,
                'sn': req.sn,
                'msg': {
                  'attr': [1, 26, 27, 28, 29, 42],
                  'data': {
                    '1': deviceIsOn ? 1 : 0,
                    '26': 417,
                    '27': deviceIsOn ? 1120 : 0,
                    '28': deviceIsOn ? 247 : 0,
                    '29': 214,
                    '42': 57605,
                  },
                },
                'res': 0,
              });
              socket.write(
                'cmd=publish&device_id=$did&topic=device_$did&message=$payload\r\n',
              );
            } else if (req.cmd == CozyLifeProtocol.cmdSet) {
              final data = req.msg['data'] as Map;
              final val = (data['1'] as num).toInt();
              deviceIsOn = val != 0;

              if (injectUnsolicitedCmd10) {
                final push = jsonEncode({
                  'cmd': 10,
                  'pv': 0,
                  'sn': '1796803399000',
                  'res': 0,
                  'msg': {
                    'attr': [1, 28],
                    'data': {'1': deviceIsOn ? 1 : 0, '28': deviceIsOn ? 247 : 0},
                  },
                });
                socket.write(
                  'cmd=publish&device_id=$did&topic=device_$did&message=$push\r\n',
                );
              }

              final ack = jsonEncode({
                'cmd': 3,
                'pv': 0,
                'sn': req.sn,
                'msg': {
                  'data': {'1': val},
                  'attr': [1],
                },
                'res': 0,
              });
              socket.write(
                'cmd=publish&device_id=$did&topic=device_$did&message=$ack\r\n',
              );
            }
          }
        });
      });
    });

    tearDown(() async {
      await server.close();
    });

    test('queryDeviceState reads live power, voltage, and current via relay',
        () async {
      final client = CozyLifeCloudTcpClient();
      final state = await client.queryDeviceState(
        host: '127.0.0.1',
        port: port,
        deviceId: 'did_test_1',
        deviceKey: 'dummy_key_1',
        token: 'dummy_token',
      );
      expect(state.isOn, isTrue);
      expect(state.powerWatts, 247);
      expect(state.voltageVolts, 214);
      expect(state.currentMa, 1120);
    });

    test('setDeviceSwitch skips unsolicited cmd 10 and toggles OFF/ON via relay',
        () async {
      injectUnsolicitedCmd10 = true;
      final client = CozyLifeCloudTcpClient();

      final offState = await client.setDeviceSwitch(
        host: '127.0.0.1',
        port: port,
        deviceId: 'did_test_1',
        deviceKey: 'dummy_key_1',
        turnOn: false,
        token: 'dummy_token',
      );
      expect(offState.isOn, isFalse);
      expect(offState.powerWatts, 0);

      final onState = await client.setDeviceSwitch(
        host: '127.0.0.1',
        port: port,
        deviceId: 'did_test_1',
        deviceKey: 'dummy_key_1',
        turnOn: true,
        token: 'dummy_token',
      );
      expect(onState.isOn, isTrue);
      expect(onState.powerWatts, 247);
    });

    test('fails fast with CozyLifeClientException when broker returns num=0',
        () async {
      brokerSubscribers = 0;
      final client = CozyLifeCloudTcpClient();
      expect(
        () => client.queryDeviceState(
          host: '127.0.0.1',
          port: port,
          deviceId: 'did_test_1',
          deviceKey: 'dummy_key_1',
        ),
        throwsA(isA<CozyLifeClientException>()),
      );
    });

    test('queryDevicesOnRelay queries 2 devices over 1 single TCP connection',
        () async {
      final client = CozyLifeCloudTcpClient();
      final results = await client.queryDevicesOnRelay(
        host: '127.0.0.1',
        port: port,
        token: 'dummy_token',
        targets: const [
          CloudRelayDeviceTarget(deviceId: 'did_1', deviceKey: 'key_1'),
          CloudRelayDeviceTarget(deviceId: 'did_2', deviceKey: 'key_2'),
        ],
      );

      expect(acceptedConnections, 1);
      expect(results.length, 2);
      expect(results['did_1']?.powerWatts, 247);
      expect(results['did_2']?.voltageVolts, 214);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:cctv380_pro/smart_socket/services/cozylife_protocol.dart';

void main() {
  group('CozyLifeProtocol encoding', () {
    test('builds valid CMD_INFO frame terminated with CRLF', () {
      final frame = CozyLifeProtocol.buildInfoFrame('1001');
      expect(frame.endsWith('\r\n'), isTrue);
      expect(
        frame.trim(),
        '{"pv":0,"cmd":0,"sn":"1001","msg":{}}',
      );
    });

    test('builds CMD_QUERY metering and default fallback frames', () {
      final meteringFrame = CozyLifeProtocol.buildQueryFrame('1002');
      expect(
        meteringFrame.trim(),
        '{"pv":0,"cmd":2,"sn":"1002","msg":{"attr":[1,26,27,28,29,42]}}',
      );

      final defaultFrame = CozyLifeProtocol.buildQueryFrame(
        '1003',
        attr: CozyLifeProtocol.defaultQueryAttrs,
      );
      expect(
        defaultFrame.trim(),
        '{"pv":0,"cmd":2,"sn":"1003","msg":{"attr":[0]}}',
      );
    });

    test('builds CMD_SET frame using 255 for ON and 0 for OFF', () {
      final onFrame = CozyLifeProtocol.buildSetSwitchFrame('1004', true);
      expect(
        onFrame.trim(),
        '{"pv":0,"cmd":3,"sn":"1004","msg":{"attr":[1],"data":{"1":255}}}',
      );

      final offFrame = CozyLifeProtocol.buildSetSwitchFrame('1005', false);
      expect(
        offFrame.trim(),
        '{"pv":0,"cmd":3,"sn":"1005","msg":{"attr":[1],"data":{"1":0}}}',
      );
    });

    test('generateSn returns <=13-digit monotonic numeric strings', () {
      const baseMs = 1796435233969;
      final sn1 = CozyLifeProtocol.generateSn(baseMs);
      final sn2 = CozyLifeProtocol.generateSn(baseMs);
      expect(sn1.length, lessThanOrEqualTo(13));
      expect(sn2.length, lessThanOrEqualTo(13));
      expect(int.parse(sn2), greaterThan(int.parse(sn1)));
    });
  });

  group('CozyLifeProtocol decoding', () {
    test('parses real 2MWESf CMD_INFO response', () {
      const raw =
          '{"pv":0,"cmd":0,"sn":"1796434272890","msg":{"did":"786768900050c2cef79f","dtp":"02","pid":"2MWESf","mac":"0050c2cef79f","ip":"192.168.1.3","rssi":-56,"sv":"1.0.2","hv":"0.0.1"},"res":0}';

      final frame = CozyLifeProtocol.parseFrame(raw);
      expect(frame, isNotNull);
      expect(frame!.isSuccess, isTrue);

      final info = frame.toDeviceInfo();
      expect(info, isNotNull);
      expect(info!.did, '786768900050c2cef79f');
      expect(info.pid, '2MWESf');
      expect(info.dtp, '02');
      expect(info.mac, '0050c2cef79f');
      expect(info.rssi, -56);
      expect(info.sv, '1.0.2');
    });

    test('parses real 2MWESf CMD_QUERY metering response', () {
      const raw =
          '{"pv":0,"cmd":2,"sn":"1796434368097","msg":{"attr":[1,26,27,28,29,42],"data":{"1":1,"26":52,"27":226,"28":49,"29":225,"42":7110}},"res":0}';

      final frame = CozyLifeProtocol.parseFrame(raw);
      expect(frame, isNotNull);

      final state = frame!.toSocketState();
      expect(state, isNotNull);
      expect(state!.isOn, isTrue);
      expect(state.energyWh, 52);
      expect(state.currentMa, 226);
      expect(state.powerWatts, 49);
      expect(state.voltageVolts, 225);
      expect(state.totalEnergyRaw, 7110);
    });

    test('treats non-zero DPID 1 (255) as ON and 0 as OFF', () {
      final onFrame = CozyLifeProtocol.parseFrame(
        '{"pv":0,"cmd":3,"sn":"1","msg":{"attr":[1],"data":{"1":255}},"res":0}',
      );
      expect(onFrame!.toSocketState()!.isOn, isTrue);

      final offFrame = CozyLifeProtocol.parseFrame(
        '{"pv":0,"cmd":2,"sn":"2","msg":{"attr":[1],"data":{"1":0}},"res":0}',
      );
      expect(offFrame!.toSocketState()!.isOn, isFalse);
    });

    test('returns null on malformed json', () {
      expect(CozyLifeProtocol.parseFrame('not-json'), isNull);
      expect(CozyLifeProtocol.parseFrame(''), isNull);
    });
  });
}

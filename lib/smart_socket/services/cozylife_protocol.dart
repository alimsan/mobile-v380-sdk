import 'dart:convert';

/// Konstanta dan helper framing JSON protokol TCP lokal CozyLife (port 5555).
class CozyLifeProtocol {
  CozyLifeProtocol._();

  static const int defaultPort = 5555;
  static const int protocolVersion = 0;

  static const int cmdInfo = 0;
  static const int cmdQuery = 2;
  static const int cmdSet = 3;
  static const int cmdReport = 10;

  /// Nilai switch ON/OFF sesuai implementasi `switch.py` resmi CozyLife.
  static const int switchOnValue = 255;
  static const int switchOffValue = 0;

  /// DPIDs untuk Metering Socket (`2MWESf`):
  /// 1=switch, 26=energy, 27=current(mA), 28=power(W), 29=voltage(V), 42=totalEnergy.
  static const List<int> meteringAttrs = [1, 26, 27, 28, 29, 42];
  static const List<int> defaultQueryAttrs = [0];

  static int _lastSn = 0;

  /// Menghasilkan sequence number monotonik 13 digit (epoch ms) sesuai batas firmware LN-02.
  static String generateSn([int? nowMs]) {
    final candidate = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final next = candidate > _lastSn ? candidate : _lastSn + 1;
    _lastSn = next;
    return next.toString();
  }

  static String buildInfoFrame(String sn) {
    return _encodeFrame(cmd: cmdInfo, sn: sn, msg: const <String, dynamic>{});
  }

  static String buildQueryFrame(
    String sn, {
    List<int> attr = meteringAttrs,
  }) {
    return _encodeFrame(
      cmd: cmdQuery,
      sn: sn,
      msg: <String, dynamic>{'attr': attr},
    );
  }

  static String buildSetSwitchFrame(String sn, bool turnOn) {
    final value = turnOn ? switchOnValue : switchOffValue;
    return _encodeFrame(
      cmd: cmdSet,
      sn: sn,
      msg: <String, dynamic>{
        'attr': <int>[1],
        'data': <String, int>{'1': value},
      },
    );
  }

  static String _encodeFrame({
    required int cmd,
    required String sn,
    required Map<String, dynamic> msg,
  }) {
    final payload = <String, dynamic>{
      'pv': protocolVersion,
      'cmd': cmd,
      'sn': sn,
      'msg': msg,
    };
    return '${jsonEncode(payload)}\r\n';
  }

  /// Mem-parsing satu baris JSON dari perangkat CozyLife. Mengembalikan `null` jika tidak valid.
  static CozyLifeFrame? parseFrame(String rawLine) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) return null;

    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;

      final cmd = (decoded['cmd'] as num?)?.toInt();
      final sn = decoded['sn']?.toString();
      if (cmd == null || sn == null || sn.isEmpty) return null;

      final pv = (decoded['pv'] as num?)?.toInt() ?? 0;
      final res = (decoded['res'] as num?)?.toInt();
      final rawMsg = decoded['msg'];
      final msg = rawMsg is Map
          ? rawMsg.map((k, v) => MapEntry(k.toString(), v))
          : const <String, dynamic>{};

      return CozyLifeFrame(
        pv: pv,
        cmd: cmd,
        sn: sn,
        msg: msg,
        res: res,
      );
    } catch (_) {
      return null;
    }
  }
}

class CozyLifeFrame {
  const CozyLifeFrame({
    required this.pv,
    required this.cmd,
    required this.sn,
    required this.msg,
    this.res,
  });

  final int pv;
  final int cmd;
  final String sn;
  final Map<String, dynamic> msg;
  final int? res;

  bool get isSuccess => res == null || res == 0;

  CozyLifeDeviceInfo? toDeviceInfo() {
    if (cmd != CozyLifeProtocol.cmdInfo) return null;
    final did = msg['did']?.toString();
    final pid = msg['pid']?.toString();
    final mac = msg['mac']?.toString();
    if (did == null && pid == null && mac == null) return null;

    return CozyLifeDeviceInfo(
      did: did ?? '',
      dtp: msg['dtp']?.toString() ?? '',
      pid: pid ?? '',
      mac: mac ?? '',
      ip: msg['ip']?.toString() ?? '',
      rssi: (msg['rssi'] as num?)?.toInt(),
      sv: msg['sv']?.toString(),
      hv: msg['hv']?.toString(),
    );
  }

  CozyLifeSocketState? toSocketState() {
    final rawData = msg['data'];
    if (rawData is! Map) return null;

    final data = <int, int>{};
    for (final entry in rawData.entries) {
      final key = int.tryParse(entry.key.toString());
      final val = entry.value is num
          ? (entry.value as num).toInt()
          : int.tryParse(entry.value.toString());
      if (key != null && val != null) {
        data[key] = val;
      }
    }

    if (!data.containsKey(1)) return null;

    return CozyLifeSocketState(
      isOn: data[1] != 0,
      energyWh: data[26],
      currentMa: data[27],
      powerWatts: data[28],
      voltageVolts: data[29],
      totalEnergyRaw: data[42],
      rawData: data,
    );
  }
}

class CozyLifeDeviceInfo {
  const CozyLifeDeviceInfo({
    required this.did,
    required this.dtp,
    required this.pid,
    required this.mac,
    required this.ip,
    this.rssi,
    this.sv,
    this.hv,
  });

  final String did;
  final String dtp;
  final String pid;
  final String mac;
  final String ip;
  final int? rssi;
  final String? sv;
  final String? hv;
}

class CozyLifeSocketState {
  const CozyLifeSocketState({
    required this.isOn,
    this.energyWh,
    this.currentMa,
    this.powerWatts,
    this.voltageVolts,
    this.totalEnergyRaw,
    this.rawData = const <int, int>{},
  });

  final bool isOn;
  final int? energyWh;
  final int? currentMa;
  final int? powerWatts;
  final int? voltageVolts;
  final int? totalEnergyRaw;
  final Map<int, int> rawData;
}

/// Sesi autentikasi CozyLife Cloud dari `/api/app/user/login`.
class CloudAuthSession {
  const CloudAuthSession({
    required this.uid,
    required this.token,
    this.email,
    this.nickname,
    this.tcpHost,
    this.tcpPort,
  });

  final int uid;
  final String token;
  final String? email;
  final String? nickname;
  final String? tcpHost;
  final int? tcpPort;

  factory CloudAuthSession.fromJson(Map<String, dynamic> json) {
    return CloudAuthSession(
      uid: (json['uid'] as num?)?.toInt() ?? 0,
      token: json['token']?.toString() ?? '',
      email: json['email']?.toString(),
      nickname: json['nickname']?.toString(),
      tcpHost: json['tcp_host']?.toString(),
      tcpPort: (json['tcp_port'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'uid': uid,
      'token': token,
      'email': email,
      'nickname': nickname,
      'tcp_host': tcpHost,
      'tcp_port': tcpPort,
    };
  }
}

/// Ringkasan perangkat terikat pada akun CozyLife dari `/api/v2/app/device_with_group/list`.
class CloudDeviceSummary {
  const CloudDeviceSummary({
    required this.deviceId,
    required this.deviceName,
    required this.productId,
    required this.modelName,
    required this.isOnline,
    this.firmwareVersion,
    this.deviceKey,
    this.cloudIp,
    this.cloudPort,
    this.wsPort,
    this.wssDomain,
    this.onlineUpdatedAt,
  });

  final String deviceId;
  final String deviceName;
  final String productId;
  final String modelName;
  final bool isOnline;
  final String? firmwareVersion;
  final String? deviceKey;
  final String? cloudIp;
  final int? cloudPort;
  final int? wsPort;
  final String? wssDomain;
  final DateTime? onlineUpdatedAt;

  factory CloudDeviceSummary.fromJson(Map<String, dynamic> json) {
    final updateEpoch = (json['is_online_update_time'] as num?)?.toInt();
    return CloudDeviceSummary(
      deviceId: json['device_id']?.toString().trim() ?? '',
      deviceName: json['device_name']?.toString().trim() ?? '',
      productId: json['device_product_id']?.toString().trim() ?? '',
      modelName: json['device_model_name']?.toString().trim() ?? '',
      isOnline: ((json['is_online'] as num?)?.toInt() ?? 0) != 0,
      firmwareVersion: json['firmware_version']?.toString().trim(),
      deviceKey: json['device_key']?.toString().trim(),
      cloudIp: json['ip']?.toString().trim(),
      cloudPort: (json['port'] as num?)?.toInt(),
      wsPort: (json['ws_port'] as num?)?.toInt(),
      wssDomain: json['wss_domain']?.toString().trim(),
      onlineUpdatedAt: updateEpoch != null && updateEpoch > 0
          ? DateTime.fromMillisecondsSinceEpoch(updateEpoch * 1000)
          : null,
    );
  }
}

/// Statistik konsumsi energi (Wh & kWh) dari `/api/app/stat/device`.
class DeviceEnergyStats {
  const DeviceEnergyStats({
    required this.todayWh,
    required this.yesterdayWh,
    required this.monthWh,
    required this.daily7DaysWh,
    required this.weekly5WeeksWh,
    required this.monthly3MonthsWh,
    required this.todaySwitchCount,
    required this.fetchedAt,
  });

  final int todayWh;
  final int yesterdayWh;
  final int monthWh;
  final Map<String, int> daily7DaysWh;
  final Map<String, int> weekly5WeeksWh;
  final Map<String, int> monthly3MonthsWh;
  final int todaySwitchCount;
  final DateTime fetchedAt;

  double get todayKwh => todayWh / 1000.0;
  double get yesterdayKwh => yesterdayWh / 1000.0;
  double get monthKwh => monthWh / 1000.0;

  Map<String, double> get daily7DaysKwh =>
      daily7DaysWh.map((k, v) => MapEntry(k, v / 1000.0));
  Map<String, double> get weekly5WeeksKwh =>
      weekly5WeeksWh.map((k, v) => MapEntry(k, v / 1000.0));
  Map<String, double> get monthly3MonthsKwh =>
      monthly3MonthsWh.map((k, v) => MapEntry(k, v / 1000.0));

  factory DeviceEnergyStats.fromJson(
    Map<String, dynamic> info, {
    DateTime? fetchedAt,
  }) {
    Map<String, int> parseMap(dynamic raw) {
      if (raw is! Map) return const <String, int>{};
      final out = <String, int>{};
      for (final entry in raw.entries) {
        final val = entry.value is num
            ? (entry.value as num).toInt()
            : int.tryParse(entry.value.toString());
        if (val != null) {
          out[entry.key.toString()] = val;
        }
      }
      return out;
    }

    final todaySwitch = info['todaySwitch'];
    final switchCount = todaySwitch is Map
        ? ((todaySwitch['count'] as num?)?.toInt() ?? 0)
        : 0;

    return DeviceEnergyStats(
      todayWh: (info['today'] as num?)?.toInt() ?? 0,
      yesterdayWh: (info['yesterday'] as num?)?.toInt() ?? 0,
      monthWh: (info['month'] as num?)?.toInt() ?? 0,
      daily7DaysWh: parseMap(info['7days']),
      weekly5WeeksWh: parseMap(info['5weeks']),
      monthly3MonthsWh: parseMap(info['3months']),
      todaySwitchCount: switchCount,
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }
}

/// Riwayat log perubahan DPID (misal DPID 1 = ON/OFF) dari `/api/app/statistic/dpid_log`.
class DpidLogEntry {
  const DpidLogEntry({
    required this.sn,
    required this.dpid,
    required this.value,
    this.timestamp,
  });

  final int sn;
  final int dpid;
  final int value;
  final DateTime? timestamp;

  bool get isSwitchOn => value != 0;

  factory DpidLogEntry.fromJson(Map<String, dynamic> json) {
    final sn = (json['sn'] as num?)?.toInt() ?? 0;
    DateTime? ts;
    if (sn > 1000000000000) {
      ts = DateTime.fromMillisecondsSinceEpoch(sn);
    } else if (sn > 1000000000) {
      ts = DateTime.fromMillisecondsSinceEpoch(sn * 1000);
    }
    return DpidLogEntry(
      sn: sn,
      dpid: (json['dpid'] as num?)?.toInt() ?? 0,
      value: (json['value'] as num?)?.toInt() ?? 0,
      timestamp: ts,
    );
  }
}

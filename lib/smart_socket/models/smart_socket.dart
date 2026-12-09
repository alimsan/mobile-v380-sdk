import 'cloud_models.dart';

const Object _unset = Object();

/// Model data untuk satu unit CozyLife Smart Socket di jaringan lokal maupun Cloud.
class SmartSocket {
  const SmartSocket({
    required this.id,
    required this.name,
    required this.ip,
    this.port = 5555,
    this.mac,
    this.did,
    this.pid,
    this.dtp,
    this.firmwareVersion,
    this.modelName,
    this.enabled = true,
    this.deviceKey,
    this.cloudHost,
    this.cloudPort,
    this.dataSource,
    this.energyStats,
    this.rssi,
    this.isOn = false,
    this.isOnline = false,
    this.isBusy = false,
    this.powerWatts,
    this.voltageVolts,
    this.currentMa,
    this.energyWh,
    this.totalEnergyRaw,
    this.lastUpdated,
    this.lastError,
  });

  final String id;
  final String name;
  final String ip;
  final int port;
  final String? mac;
  final String? did;
  final String? pid;
  final String? dtp;
  final String? firmwareVersion;
  final String? modelName;
  final bool enabled;
  final String? deviceKey;
  final String? cloudHost;
  final int? cloudPort;
  final String? dataSource;
  final DeviceEnergyStats? energyStats;
  final int? rssi;
  final bool isOn;
  final bool isOnline;
  final bool isBusy;
  final int? powerWatts;
  final int? voltageVolts;
  final int? currentMa;
  final int? energyWh;
  final int? totalEnergyRaw;
  final DateTime? lastUpdated;
  final String? lastError;

  /// Mengembalikan alamat MAC terformat `aa:bb:cc:dd:ee:ff` jika tersedia.
  String? get formattedMac {
    final normalized = normalizeMac(mac);
    if (normalized == null || normalized.length != 12) return mac;
    final parts = <String>[];
    for (var i = 0; i < 12; i += 2) {
      parts.add(normalized.substring(i, i + 2));
    }
    return parts.join(':');
  }

  /// Arus listrik dalam satuan Ampere.
  double? get currentAmps => currentMa == null ? null : currentMa! / 1000.0;

  /// Menandakan soket memiliki data telemetry daya/tegangan/arus.
  bool get hasMeteringData =>
      powerWatts != null || voltageVolts != null || currentMa != null;

  static String? normalizeMac(String? rawMac) {
    if (rawMac == null) return null;
    final cleaned = rawMac.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toLowerCase();
    return cleaned.isEmpty ? null : cleaned;
  }

  SmartSocket copyWith({
    String? id,
    String? name,
    String? ip,
    int? port,
    Object? mac = _unset,
    Object? did = _unset,
    Object? pid = _unset,
    Object? dtp = _unset,
    Object? firmwareVersion = _unset,
    Object? modelName = _unset,
    bool? enabled,
    Object? deviceKey = _unset,
    Object? cloudHost = _unset,
    Object? cloudPort = _unset,
    Object? dataSource = _unset,
    Object? energyStats = _unset,
    Object? rssi = _unset,
    bool? isOn,
    bool? isOnline,
    bool? isBusy,
    Object? powerWatts = _unset,
    Object? voltageVolts = _unset,
    Object? currentMa = _unset,
    Object? energyWh = _unset,
    Object? totalEnergyRaw = _unset,
    Object? lastUpdated = _unset,
    Object? lastError = _unset,
  }) {
    return SmartSocket(
      id: id ?? this.id,
      name: name ?? this.name,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      mac: mac == _unset ? this.mac : mac as String?,
      did: did == _unset ? this.did : did as String?,
      pid: pid == _unset ? this.pid : pid as String?,
      dtp: dtp == _unset ? this.dtp : dtp as String?,
      firmwareVersion: firmwareVersion == _unset
          ? this.firmwareVersion
          : firmwareVersion as String?,
      modelName: modelName == _unset ? this.modelName : modelName as String?,
      enabled: enabled ?? this.enabled,
      deviceKey: deviceKey == _unset ? this.deviceKey : deviceKey as String?,
      cloudHost: cloudHost == _unset ? this.cloudHost : cloudHost as String?,
      cloudPort: cloudPort == _unset ? this.cloudPort : cloudPort as int?,
      dataSource:
          dataSource == _unset ? this.dataSource : dataSource as String?,
      energyStats: energyStats == _unset
          ? this.energyStats
          : energyStats as DeviceEnergyStats?,
      rssi: rssi == _unset ? this.rssi : rssi as int?,
      isOn: isOn ?? this.isOn,
      isOnline: isOnline ?? this.isOnline,
      isBusy: isBusy ?? this.isBusy,
      powerWatts: powerWatts == _unset ? this.powerWatts : powerWatts as int?,
      voltageVolts:
          voltageVolts == _unset ? this.voltageVolts : voltageVolts as int?,
      currentMa: currentMa == _unset ? this.currentMa : currentMa as int?,
      energyWh: energyWh == _unset ? this.energyWh : energyWh as int?,
      totalEnergyRaw: totalEnergyRaw == _unset
          ? this.totalEnergyRaw
          : totalEnergyRaw as int?,
      lastUpdated:
          lastUpdated == _unset ? this.lastUpdated : lastUpdated as DateTime?,
      lastError: lastError == _unset ? this.lastError : lastError as String?,
    );
  }

  /// Serialisasi standar JSON untuk file starter, import/export, dan penyimpanan lokal.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'ip': ip,
      'port': port,
      'mac': formattedMac,
      'did': did,
      'pid': pid,
      'dtp': dtp,
      'firmwareVersion': firmwareVersion,
      'modelName': modelName,
      'enabled': enabled,
      if (deviceKey != null) 'deviceKey': deviceKey,
      if (cloudHost != null) 'cloudHost': cloudHost,
      if (cloudPort != null) 'cloudPort': cloudPort,
    };
  }

  factory SmartSocket.fromJson(Map<String, dynamic> json) {
    final ip = (json['ip'] as String?)?.trim() ?? '';
    final id = (json['id'] as String?)?.trim();
    final did = (json['did'] as String?)?.trim();
    final name = (json['name'] as String?)?.trim();
    final modelName = (json['modelName'] as String?)?.trim();
    final deviceKey = (json['deviceKey'] as String?)?.trim();
    final cloudHost = (json['cloudHost'] as String?)?.trim();

    return SmartSocket(
      id: (id != null && id.isNotEmpty)
          ? id
          : ((did != null && did.isNotEmpty) ? did : ip),
      name: (name != null && name.isNotEmpty) ? name : 'Socket $ip',
      ip: ip,
      port: (json['port'] as num?)?.toInt() ?? 5555,
      mac: normalizeMac(json['mac'] as String?),
      did: (did != null && did.isNotEmpty) ? did : null,
      pid: (json['pid'] as String?)?.trim(),
      dtp: (json['dtp'] as String?)?.trim(),
      firmwareVersion: (json['firmwareVersion'] as String?)?.trim(),
      modelName: (modelName != null && modelName.isNotEmpty) ? modelName : null,
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      deviceKey: (deviceKey != null && deviceKey.isNotEmpty) ? deviceKey : null,
      cloudHost: (cloudHost != null && cloudHost.isNotEmpty) ? cloudHost : null,
      cloudPort: (json['cloudPort'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toStorageJson() => toJson();

  factory SmartSocket.fromStorageJson(Map<String, dynamic> json) =>
      SmartSocket.fromJson(json);
}

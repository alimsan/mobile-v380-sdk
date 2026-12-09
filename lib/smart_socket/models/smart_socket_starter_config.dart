import 'dart:convert';

import '../services/cozylife_protocol.dart';
import 'smart_socket.dart';

/// Konfigurasi parameter jaringan untuk inisialisasi koneksi CozyLife lokal.
class StarterNetworkConfig {
  const StarterNetworkConfig({
    this.subnetPrefix = '192.168.1',
    this.defaultPort = CozyLifeProtocol.defaultPort,
    this.connectTimeoutMs = 2000,
    this.responseTimeoutMs = 2500,
    this.autoRefreshSeconds = 5,
    this.autoRelocateByMac = true,
  });

  static const StarterNetworkConfig defaults = StarterNetworkConfig();

  final String subnetPrefix;
  final int defaultPort;
  final int connectTimeoutMs;
  final int responseTimeoutMs;
  final int autoRefreshSeconds;
  final bool autoRelocateByMac;

  factory StarterNetworkConfig.fromJson(Map<String, dynamic> json) {
    final prefix = (json['subnetPrefix'] as String?)?.trim();
    return StarterNetworkConfig(
      subnetPrefix:
          (prefix != null && prefix.isNotEmpty) ? prefix : '192.168.1',
      defaultPort:
          (json['defaultPort'] as num?)?.toInt() ?? CozyLifeProtocol.defaultPort,
      connectTimeoutMs: (json['connectTimeoutMs'] as num?)?.toInt() ?? 2000,
      responseTimeoutMs: (json['responseTimeoutMs'] as num?)?.toInt() ?? 2500,
      autoRefreshSeconds: (json['autoRefreshSeconds'] as num?)?.toInt() ?? 5,
      autoRelocateByMac: json['autoRelocateByMac'] is bool
          ? json['autoRelocateByMac'] as bool
          : true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'subnetPrefix': subnetPrefix,
      'defaultPort': defaultPort,
      'connectTimeoutMs': connectTimeoutMs,
      'responseTimeoutMs': responseTimeoutMs,
      'autoRefreshSeconds': autoRefreshSeconds,
      'autoRelocateByMac': autoRelocateByMac,
    };
  }
}

/// Konfigurasi parameter protokol CozyLife di file starter JSON.
class StarterProtocolConfig {
  const StarterProtocolConfig({
    this.vendor = 'CozyLife',
    this.protocolVersion = CozyLifeProtocol.protocolVersion,
    this.switchDpid = 1,
    this.switchOnValue = CozyLifeProtocol.switchOnValue,
    this.switchOffValue = CozyLifeProtocol.switchOffValue,
    this.meteringAttrs = CozyLifeProtocol.meteringAttrs,
  });

  static const StarterProtocolConfig defaults = StarterProtocolConfig();

  final String vendor;
  final int protocolVersion;
  final int switchDpid;
  final int switchOnValue;
  final int switchOffValue;
  final List<int> meteringAttrs;

  factory StarterProtocolConfig.fromJson(Map<String, dynamic> json) {
    final vendor = (json['vendor'] as String?)?.trim();
    final rawAttrs = json['meteringAttrs'];
    final parsedAttrs = rawAttrs is List
        ? rawAttrs
            .whereType<num>()
            .map((e) => e.toInt())
            .toList(growable: false)
        : CozyLifeProtocol.meteringAttrs;

    return StarterProtocolConfig(
      vendor: (vendor != null && vendor.isNotEmpty) ? vendor : 'CozyLife',
      protocolVersion: (json['protocolVersion'] as num?)?.toInt() ??
          CozyLifeProtocol.protocolVersion,
      switchDpid: (json['switchDpid'] as num?)?.toInt() ?? 1,
      switchOnValue: (json['switchOnValue'] as num?)?.toInt() ??
          CozyLifeProtocol.switchOnValue,
      switchOffValue: (json['switchOffValue'] as num?)?.toInt() ??
          CozyLifeProtocol.switchOffValue,
      meteringAttrs: parsedAttrs.isNotEmpty
          ? parsedAttrs
          : CozyLifeProtocol.meteringAttrs,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'vendor': vendor,
      'protocolVersion': protocolVersion,
      'switchDpid': switchDpid,
      'switchOnValue': switchOnValue,
      'switchOffValue': switchOffValue,
      'meteringAttrs': meteringAttrs,
    };
  }
}

/// Model JSON starter lengkap (`assets/smart_sockets_starter.json`) untuk koneksi Smart Socket.
class SmartSocketStarterConfig {
  const SmartSocketStarterConfig({
    this.version = 1,
    this.network = StarterNetworkConfig.defaults,
    this.protocol = StarterProtocolConfig.defaults,
    required this.sockets,
  });

  final int version;
  final StarterNetworkConfig network;
  final StarterProtocolConfig protocol;
  final List<SmartSocket> sockets;

  factory SmartSocketStarterConfig.fromJson(Map<String, dynamic> json) {
    final rawNetwork = json['network'];
    final rawProtocol = json['protocol'];
    final rawSockets = json['sockets'];

    final sockets = rawSockets is List
        ? rawSockets
            .whereType<Map>()
            .map(
              (item) => SmartSocket.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
            )
            .where((s) => s.ip.isNotEmpty)
            .toList(growable: false)
        : const <SmartSocket>[];

    return SmartSocketStarterConfig(
      version: (json['version'] as num?)?.toInt() ?? 1,
      network: rawNetwork is Map
          ? StarterNetworkConfig.fromJson(
              rawNetwork.map((k, v) => MapEntry(k.toString(), v)),
            )
          : StarterNetworkConfig.defaults,
      protocol: rawProtocol is Map
          ? StarterProtocolConfig.fromJson(
              rawProtocol.map((k, v) => MapEntry(k.toString(), v)),
            )
          : StarterProtocolConfig.defaults,
      sockets: sockets,
    );
  }

  factory SmartSocketStarterConfig.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException(
        'Root JSON starter harus berupa objek {"sockets": [...]}.',
      );
    }
    return SmartSocketStarterConfig.fromJson(
      decoded.map((k, v) => MapEntry(k.toString(), v)),
    );
  }

  /// Mendukung parsing dari format starter lengkap `{"sockets": [...]}` maupun array JSON `[...]`.
  static List<SmartSocket> parseSocketsInput(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('JSON tidak boleh kosong.');
    }

    final decoded = jsonDecode(trimmed);
    late final List<SmartSocket> parsed;

    if (decoded is Map) {
      final config = SmartSocketStarterConfig.fromJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
      parsed = config.sockets;
    } else if (decoded is List) {
      parsed = decoded
          .whereType<Map>()
          .map(
            (e) => SmartSocket.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .where((s) => s.ip.isNotEmpty)
          .toList(growable: false);
    } else {
      throw const FormatException(
        'Format JSON harus berupa objek {"sockets": [...]} atau array [...].',
      );
    }

    if (parsed.isEmpty) {
      throw const FormatException(
        'Tidak ada data socket dengan alamat IP yang valid di JSON.',
      );
    }
    return parsed;
  }

  Map<String, dynamic> toJson() {
    return {
      'version': version,
      'network': network.toJson(),
      'protocol': protocol.toJson(),
      'sockets': sockets.map((s) => s.toJson()).toList(growable: false),
    };
  }

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  SmartSocketStarterConfig copyWith({
    int? version,
    StarterNetworkConfig? network,
    StarterProtocolConfig? protocol,
    List<SmartSocket>? sockets,
  }) {
    return SmartSocketStarterConfig(
      version: version ?? this.version,
      network: network ?? this.network,
      protocol: protocol ?? this.protocol,
      sockets: sockets ?? this.sockets,
    );
  }

  /// Fallback bawaan jika asset JSON belum termuat (4 socket CozyLife router F660).
  factory SmartSocketStarterConfig.fallback() {
    return const SmartSocketStarterConfig(
      sockets: [
        SmartSocket(
          id: '786768900050c2cef79f',
          name: 'Socket Air',
          ip: '192.168.1.3',
          mac: '0050c2cef79f',
          did: '786768900050c2cef79f',
          pid: '2MWESf',
          dtp: '02',
          modelName: 'Metering Socket',
        ),
        SmartSocket(
          id: '793865490050c26d50d7',
          name: 'Socket 2',
          ip: '192.168.1.4',
          mac: '0050c26d50d7',
          did: '793865490050c26d50d7',
          pid: '2MWESf',
          dtp: '02',
          modelName: 'Metering Socket',
        ),
        SmartSocket(
          id: '786769420050c27190d4',
          name: 'Polytron AC',
          ip: '192.168.1.5',
          mac: '0050c27190d4',
          did: '786769420050c27190d4',
          pid: '2MWESf',
          dtp: '02',
          modelName: 'Metering Socket',
        ),
        SmartSocket(
          id: '793866100050c2a68cc8',
          name: 'Socket PC',
          ip: '192.168.1.2',
          mac: '0050c2a68cc8',
          did: '793866100050c2a68cc8',
          pid: '2MWESf',
          dtp: '02',
          modelName: 'Metering Socket',
        ),
      ],
    );
  }
}

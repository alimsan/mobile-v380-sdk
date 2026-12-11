import 'dart:convert';
import 'package:flutter/services.dart';
import '../models/camera_config.dart';

class CameraStarterDefaults {
  const CameraStarterDefaults({
    this.v380Port = 8800,
    this.icam365SignalingPort = 9000,
    this.thumbnailCaptureSeconds = CameraConfig.defaultThumbnailCaptureSeconds,
    this.connectionMode = ConnectionMode.auto,
  });

  static const CameraStarterDefaults defaults = CameraStarterDefaults();

  final int v380Port;
  final int icam365SignalingPort;
  final int thumbnailCaptureSeconds;
  final ConnectionMode connectionMode;

  factory CameraStarterDefaults.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['connectionMode'] as String?)?.trim();
    final mode = ConnectionMode.values.firstWhere(
      (m) => m.name == rawMode,
      orElse: () => ConnectionMode.auto,
    );
    final rawThumb = (json['thumbnailCaptureSeconds'] as num?)?.toInt();
    return CameraStarterDefaults(
      v380Port: (json['v380Port'] as num?)?.toInt() ?? 8800,
      icam365SignalingPort: (json['icam365SignalingPort'] as num?)?.toInt() ?? 9000,
      thumbnailCaptureSeconds:
          (rawThumb ?? CameraConfig.defaultThumbnailCaptureSeconds).clamp(
        CameraConfig.minThumbnailCaptureSeconds,
        CameraConfig.maxThumbnailCaptureSeconds,
      ),
      connectionMode: mode,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'v380Port': v380Port,
      'icam365SignalingPort': icam365SignalingPort,
      'thumbnailCaptureSeconds': thumbnailCaptureSeconds,
      'connectionMode': connectionMode.name,
    };
  }
}

class CameraStarterEntry {
  const CameraStarterEntry({
    required this.config,
    this.enabled = true,
  });

  final CameraConfig config;
  final bool enabled;

  bool get isUsable {
    if (!enabled) return false;
    if (config.isIcam365) {
      return config.cloudDeviceId.trim().isNotEmpty &&
          config.cloudSignalConfig.trim().isNotEmpty;
    }
    return config.ip.trim().isNotEmpty ||
        config.deviceId > 0 ||
        (config.useCustomRtsp && config.customRtspUrl.trim().isNotEmpty);
  }
}

class CameraStarterConfig {
  const CameraStarterConfig({
    this.version = 1,
    this.defaults = CameraStarterDefaults.defaults,
    this.entries = const [],
  });

  static const CameraStarterConfig empty = CameraStarterConfig();

  final int version;
  final CameraStarterDefaults defaults;
  final List<CameraStarterEntry> entries;

  List<CameraConfig> get usableCameras => entries
      .where((e) => e.isUsable)
      .map((e) => e.config)
      .toList(growable: false);

  CameraConfig? findNetworkHint({
    String? cloudDeviceId,
    String? mac,
    String? name,
  }) {
    final normMac = (mac ?? '').trim().toLowerCase();
    final normName = (name ?? '').trim().toLowerCase();
    final normCloud = (cloudDeviceId ?? '').trim();

    for (final entry in entries) {
      final c = entry.config;
      if (normCloud.isNotEmpty && c.cloudDeviceId == normCloud) return c;
      if (normMac.isNotEmpty &&
          c.mac.isNotEmpty &&
          c.mac.toLowerCase() == normMac) {
        return c;
      }
      if (normName.isNotEmpty && c.name.toLowerCase().contains(normName)) {
        return c;
      }
    }
    for (final entry in entries) {
      if (entry.config.isIcam365 && entry.config.ip.trim().isNotEmpty) {
        return entry.config;
      }
    }
    return null;
  }

  factory CameraStarterConfig.fromJson(Map<String, dynamic> json) {
    final rawDefaults = json['defaults'];
    final defaults = rawDefaults is Map
        ? CameraStarterDefaults.fromJson(
            rawDefaults.map((k, v) => MapEntry(k.toString(), v)),
          )
        : CameraStarterDefaults.defaults;

    final rawCameras = json['cameras'];
    final parsed = <CameraStarterEntry>[];
    if (rawCameras is List) {
      for (int i = 0; i < rawCameras.length; i++) {
        final item = rawCameras[i];
        if (item is! Map) continue;
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        final cfg = CameraConfig.fromJson(map);
        final withId = cfg.id.isNotEmpty ? cfg : cfg.copyWith(id: 'starter_${i + 1}');
        final enabled = map['enabled'] is bool ? map['enabled'] as bool : true;
        parsed.add(CameraStarterEntry(config: withId, enabled: enabled));
      }
    }

    return CameraStarterConfig(
      version: (json['version'] as num?)?.toInt() ?? 1,
      defaults: defaults,
      entries: parsed,
    );
  }

  factory CameraStarterConfig.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson.trim());
    if (decoded is List) {
      return CameraStarterConfig.fromJson({'cameras': decoded});
    }
    if (decoded is Map) {
      return CameraStarterConfig.fromJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    throw const FormatException(
      'Format JSON harus berupa objek {"cameras": [...]} atau array [...].',
    );
  }

  static List<CameraConfig> parseCamerasInput(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('JSON tidak boleh kosong.');
    }
    final cfg = CameraStarterConfig.fromJsonString(trimmed);
    final list = cfg.entries
        .where((e) => e.enabled)
        .map((e) => e.config)
        .where(
          (c) =>
              c.ip.trim().isNotEmpty ||
              c.deviceId > 0 ||
              c.cloudDeviceId.trim().isNotEmpty ||
              (c.useCustomRtsp && c.customRtspUrl.trim().isNotEmpty),
        )
        .toList(growable: false);
    if (list.isEmpty) {
      throw const FormatException(
        'Tidak ada konfigurasi kamera yang valid di JSON.',
      );
    }
    return list;
  }

  static String exportJson(
    List<CameraConfig> cameras, {
    CameraStarterDefaults defaults = CameraStarterDefaults.defaults,
    bool includeSecrets = false,
  }) {
    final payload = {
      'version': 1,
      'defaults': defaults.toJson(),
      'cameras': cameras
          .map((c) => c.toJson(includeSecret: includeSecrets))
          .toList(growable: false),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }
}

class CameraStarterConfigService {
  static const String defaultAssetPath = 'assets/cameras_starter.json';

  Future<CameraStarterConfig> loadFromAsset({
    AssetBundle? bundle,
    String assetPath = defaultAssetPath,
  }) async {
    try {
      final raw = await (bundle ?? rootBundle).loadString(assetPath);
      return CameraStarterConfig.fromJsonString(raw);
    } catch (_) {
      return CameraStarterConfig.empty;
    }
  }
}

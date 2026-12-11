import 'package:flutter/services.dart' show rootBundle;
import '../models/camera_config.dart';

class Icam365EnvConfig {
  const Icam365EnvConfig({
    this.apiBaseUrl = 'https://api-ea01.tange365.com',
    this.openApiBaseUrl = 'https://openapi-ea01.tange365.com',
    this.email = '',
    this.password = '',
    this.token = '',
  });

  static const Icam365EnvConfig empty = Icam365EnvConfig();

  final String apiBaseUrl;
  final String openApiBaseUrl;
  final String email;
  final String password;
  final String token;

  bool get hasCredentials => email.trim().isNotEmpty;
  bool get hasToken => token.trim().isNotEmpty;
  bool get isConfigured => hasToken || hasCredentials;
}

class EnvConfig {
  static Map<String, String> _runtimeEnv = {};

  static const String _compileTimeGlobalThumbSec =
      String.fromEnvironment('CCTV_THUMBNAIL_SECONDS');
  static const String _compileTimeIcamApiBaseUrl =
      String.fromEnvironment('ICAM365_API_BASE_URL');
  static const String _compileTimeIcamOpenApiBaseUrl =
      String.fromEnvironment('ICAM365_OPENAPI_BASE_URL');
  static const String _compileTimeIcamEmail =
      String.fromEnvironment('ICAM365_EMAIL');
  static const String _compileTimeIcamPassword =
      String.fromEnvironment('ICAM365_PASSWORD');
  static const String _compileTimeIcamToken =
      String.fromEnvironment('ICAM365_TOKEN');

  static const List<_EnvSlot> _compileTimeSlots = [
    _EnvSlot(
      index: 1,
      id: String.fromEnvironment('CCTV_1_ID'),
      name: String.fromEnvironment('CCTV_1_NAME'),
      ip: String.fromEnvironment('CCTV_1_IP'),
      port: String.fromEnvironment('CCTV_1_PORT'),
      deviceId: String.fromEnvironment('CCTV_1_DEVICE_ID'),
      mac: String.fromEnvironment('CCTV_1_MAC'),
      username: String.fromEnvironment('CCTV_1_USERNAME'),
      password: String.fromEnvironment('CCTV_1_PASSWORD'),
      hd: String.fromEnvironment('CCTV_1_HD'),
      thumbnailSeconds: String.fromEnvironment('CCTV_1_THUMBNAIL_SECONDS'),
      mode: String.fromEnvironment('CCTV_1_MODE'),
      provider: String.fromEnvironment('CCTV_1_PROVIDER'),
      cloudDeviceId: String.fromEnvironment('CCTV_1_CLOUD_ID'),
      cloudSignalConfig: String.fromEnvironment('CCTV_1_SIGNAL_CONFIG'),
    ),
    _EnvSlot(
      index: 2,
      id: String.fromEnvironment('CCTV_2_ID'),
      name: String.fromEnvironment('CCTV_2_NAME'),
      ip: String.fromEnvironment('CCTV_2_IP'),
      port: String.fromEnvironment('CCTV_2_PORT'),
      deviceId: String.fromEnvironment('CCTV_2_DEVICE_ID'),
      mac: String.fromEnvironment('CCTV_2_MAC'),
      username: String.fromEnvironment('CCTV_2_USERNAME'),
      password: String.fromEnvironment('CCTV_2_PASSWORD'),
      hd: String.fromEnvironment('CCTV_2_HD'),
      thumbnailSeconds: String.fromEnvironment('CCTV_2_THUMBNAIL_SECONDS'),
      mode: String.fromEnvironment('CCTV_2_MODE'),
      provider: String.fromEnvironment('CCTV_2_PROVIDER'),
      cloudDeviceId: String.fromEnvironment('CCTV_2_CLOUD_ID'),
      cloudSignalConfig: String.fromEnvironment('CCTV_2_SIGNAL_CONFIG'),
    ),
    _EnvSlot(
      index: 3,
      id: String.fromEnvironment('CCTV_3_ID'),
      name: String.fromEnvironment('CCTV_3_NAME'),
      ip: String.fromEnvironment('CCTV_3_IP'),
      port: String.fromEnvironment('CCTV_3_PORT'),
      deviceId: String.fromEnvironment('CCTV_3_DEVICE_ID'),
      mac: String.fromEnvironment('CCTV_3_MAC'),
      username: String.fromEnvironment('CCTV_3_USERNAME'),
      password: String.fromEnvironment('CCTV_3_PASSWORD'),
      hd: String.fromEnvironment('CCTV_3_HD'),
      thumbnailSeconds: String.fromEnvironment('CCTV_3_THUMBNAIL_SECONDS'),
      mode: String.fromEnvironment('CCTV_3_MODE'),
      provider: String.fromEnvironment('CCTV_3_PROVIDER'),
      cloudDeviceId: String.fromEnvironment('CCTV_3_CLOUD_ID'),
      cloudSignalConfig: String.fromEnvironment('CCTV_3_SIGNAL_CONFIG'),
    ),
    _EnvSlot(
      index: 4,
      id: String.fromEnvironment('CCTV_4_ID'),
      name: String.fromEnvironment('CCTV_4_NAME'),
      ip: String.fromEnvironment('CCTV_4_IP'),
      port: String.fromEnvironment('CCTV_4_PORT'),
      deviceId: String.fromEnvironment('CCTV_4_DEVICE_ID'),
      mac: String.fromEnvironment('CCTV_4_MAC'),
      username: String.fromEnvironment('CCTV_4_USERNAME'),
      password: String.fromEnvironment('CCTV_4_PASSWORD'),
      hd: String.fromEnvironment('CCTV_4_HD'),
      thumbnailSeconds: String.fromEnvironment('CCTV_4_THUMBNAIL_SECONDS'),
      mode: String.fromEnvironment('CCTV_4_MODE'),
      provider: String.fromEnvironment('CCTV_4_PROVIDER'),
      cloudDeviceId: String.fromEnvironment('CCTV_4_CLOUD_ID'),
      cloudSignalConfig: String.fromEnvironment('CCTV_4_SIGNAL_CONFIG'),
    ),
  ];

  static Future<void> load({String assetPath = '.env'}) async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      _runtimeEnv = parseDotEnv(raw);
    } catch (_) {
      _runtimeEnv = {};
    }
  }

  static Map<String, String> parseDotEnv(String content) {
    final map = <String, String>{};
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('export ')) {
        line = line.substring(7).trim();
      }
      final eqIdx = line.indexOf('=');
      if (eqIdx <= 0) continue;

      final key = line.substring(0, eqIdx).trim();
      var value = line.substring(eqIdx + 1).trim();

      if (value.isNotEmpty && (value.startsWith('"') || value.startsWith("'"))) {
        final quote = value[0];
        final closeIdx = value.indexOf(quote, 1);
        if (closeIdx > 0) {
          value = value.substring(1, closeIdx);
        }
      } else {
        final commentIdx = value.indexOf(' #');
        if (commentIdx >= 0) {
          value = value.substring(0, commentIdx).trim();
        }
      }

      if (key.isNotEmpty) {
        map[key] = value;
      }
    }
    return map;
  }

  static List<CameraConfig> defaultCameras() {
    final merged = <String, String>{..._runtimeEnv};
    if (_compileTimeGlobalThumbSec.isNotEmpty) {
      merged['CCTV_THUMBNAIL_SECONDS'] = _compileTimeGlobalThumbSec;
    }
    for (final slot in _compileTimeSlots) {
      final prefix = 'CCTV_${slot.index}_';
      void putIfSet(String suffix, String value) {
        if (value.isNotEmpty) merged['$prefix$suffix'] = value;
      }

      putIfSet('ID', slot.id);
      putIfSet('NAME', slot.name);
      putIfSet('IP', slot.ip);
      putIfSet('PORT', slot.port);
      putIfSet('DEVICE_ID', slot.deviceId);
      putIfSet('MAC', slot.mac);
      putIfSet('USERNAME', slot.username);
      putIfSet('PASSWORD', slot.password);
      putIfSet('HD', slot.hd);
      putIfSet('THUMBNAIL_SECONDS', slot.thumbnailSeconds);
      putIfSet('MODE', slot.mode);
      putIfSet('PROVIDER', slot.provider);
      putIfSet('CLOUD_ID', slot.cloudDeviceId);
      putIfSet('SIGNAL_CONFIG', slot.cloudSignalConfig);
    }
    return camerasFromMap(merged);
  }

  static Icam365EnvConfig icam365Config([Map<String, String>? overrideMap]) {
    final env = overrideMap ?? _runtimeEnv;
    String pick(String key, String fallback, String defineVal) {
      if (overrideMap == null && defineVal.trim().isNotEmpty) {
        return defineVal.trim();
      }
      final v = env[key]?.trim();
      if (v != null && v.isNotEmpty) return v;
      if (defineVal.trim().isNotEmpty) return defineVal.trim();
      return fallback;
    }

    return Icam365EnvConfig(
      apiBaseUrl: pick(
        'ICAM365_API_BASE_URL',
        'https://api-ea01.tange365.com',
        _compileTimeIcamApiBaseUrl,
      ),
      openApiBaseUrl: pick(
        'ICAM365_OPENAPI_BASE_URL',
        'https://openapi-ea01.tange365.com',
        _compileTimeIcamOpenApiBaseUrl,
      ),
      email: pick('ICAM365_EMAIL', '', _compileTimeIcamEmail),
      password: pick('ICAM365_PASSWORD', '', _compileTimeIcamPassword),
      token: pick('ICAM365_TOKEN', '', _compileTimeIcamToken),
    );
  }

  static List<CameraConfig> camerasFromMap(Map<String, String> env) {
    final result = <CameraConfig>[];
    for (int i = 1; i <= 4; i++) {
      final prefix = 'CCTV_${i}_';
      final cam = _buildCamera(
        _EnvSlot(
          index: i,
          id: env['${prefix}ID'] ?? '',
          name: env['${prefix}NAME'] ?? '',
          ip: env['${prefix}IP'] ?? '',
          port: env['${prefix}PORT'] ?? '',
          deviceId: env['${prefix}DEVICE_ID'] ?? '',
          mac: env['${prefix}MAC'] ?? '',
          username: env['${prefix}USERNAME'] ?? '',
          password: env['${prefix}PASSWORD'] ?? '',
          hd: env['${prefix}HD'] ?? '',
          thumbnailSeconds:
              env['${prefix}THUMBNAIL_SECONDS'] ??
                  env['CCTV_THUMBNAIL_SECONDS'] ??
                  '',
          mode: env['${prefix}MODE'] ?? '',
          provider: env['${prefix}PROVIDER'] ?? '',
          cloudDeviceId: env['${prefix}CLOUD_ID'] ?? '',
          cloudSignalConfig: env['${prefix}SIGNAL_CONFIG'] ?? '',
        ),
      );
      if (cam != null) result.add(cam);
    }
    return result;
  }

  static ConnectionMode _parseConnectionMode(String raw) {
    final normalized = raw.trim().toLowerCase();
    if (normalized == 'lan' || normalized == 'lanonly') {
      return ConnectionMode.lanOnly;
    }
    if (normalized == 'cloud' ||
        normalized == 'cloudrelay' ||
        normalized == 'relay') {
      return ConnectionMode.cloudRelay;
    }
    return ConnectionMode.auto;
  }

  static CameraProvider _parseProvider(String raw) {
    final normalized = raw.trim().toLowerCase();
    if (normalized == 'icam365' || normalized == 'icam' || normalized == 'tange') {
      return CameraProvider.icam365;
    }
    return CameraProvider.v380;
  }

  static CameraConfig? _buildCamera(_EnvSlot slot) {
    final ip = slot.ip.trim();
    final deviceId = int.tryParse(slot.deviceId.trim()) ?? 0;
    final provider = _parseProvider(slot.provider);
    final cloudDeviceId = slot.cloudDeviceId.trim();
    final cloudSignalConfig = slot.cloudSignalConfig.trim();
    if (provider == CameraProvider.v380 && ip.isEmpty && deviceId <= 0) {
      return null;
    }
    if (provider == CameraProvider.icam365 &&
        cloudDeviceId.isEmpty &&
        ip.isEmpty) {
      return null;
    }

    final defaultPort = provider == CameraProvider.icam365 ? 9000 : 8800;
    final port = int.tryParse(slot.port.trim()) ?? defaultPort;
    final id = slot.id.trim().isNotEmpty
        ? slot.id.trim()
        : (cloudDeviceId.isNotEmpty
            ? 'icam_$cloudDeviceId'
            : (deviceId > 0 ? 'cam_$deviceId' : 'cam_${slot.index}'));
    final name =
        slot.name.trim().isNotEmpty ? slot.name.trim() : 'CCTV ${slot.index}';
    final username =
        slot.username.trim().isNotEmpty ? slot.username.trim() : 'admin';
    final hdRaw = slot.hd.trim().toLowerCase();
    final hdQuality = hdRaw.isEmpty ? true : (hdRaw != 'false' && hdRaw != '0');
    final rawThumbSec = int.tryParse(slot.thumbnailSeconds.trim());
    final thumbSeconds =
        (rawThumbSec ?? CameraConfig.defaultThumbnailCaptureSeconds).clamp(
      CameraConfig.minThumbnailCaptureSeconds,
      CameraConfig.maxThumbnailCaptureSeconds,
    );

    return CameraConfig(
      id: id,
      name: name,
      ip: ip,
      port: port > 0 ? port : defaultPort,
      deviceId: deviceId,
      mac: slot.mac.trim(),
      username: username,
      password: slot.password,
      hdQuality: hdQuality,
      thumbnailCaptureSeconds: thumbSeconds,
      connectionMode: _parseConnectionMode(slot.mode),
      provider: provider,
      cloudDeviceId: cloudDeviceId,
      cloudSignalConfig: cloudSignalConfig,
    );
  }
}

class _EnvSlot {
  final int index;
  final String id;
  final String name;
  final String ip;
  final String port;
  final String deviceId;
  final String mac;
  final String username;
  final String password;
  final String hd;
  final String thumbnailSeconds;
  final String mode;
  final String provider;
  final String cloudDeviceId;
  final String cloudSignalConfig;

  const _EnvSlot({
    required this.index,
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    required this.deviceId,
    required this.mac,
    required this.username,
    required this.password,
    required this.hd,
    required this.thumbnailSeconds,
    this.mode = '',
    this.provider = '',
    this.cloudDeviceId = '',
    this.cloudSignalConfig = '',
  });
}

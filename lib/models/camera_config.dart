import '../config/env_config.dart';

enum ConnectionMode { auto, lanOnly, cloudRelay }

enum CameraProvider { v380, icam365 }

class CameraConfig {
  static const int defaultThumbnailCaptureSeconds = 6;
  static const int minThumbnailCaptureSeconds = 1;
  static const int maxThumbnailCaptureSeconds = 60;

  final String id;
  final String name;
  final String ip;
  final int port;
  final int deviceId;
  final String mac;
  final String username;
  final String password;
  final bool hdQuality;
  final bool useCustomRtsp;
  final String customRtspUrl;
  final int thumbnailCaptureSeconds;
  final ConnectionMode connectionMode;
  final CameraProvider provider;
  final String cloudDeviceId;
  final String cloudSignalConfig;
  final String coverImageUrl;

  const CameraConfig({
    required this.id,
    required this.name,
    required this.ip,
    this.port = 8800,
    required this.deviceId,
    this.mac = '',
    this.username = 'admin',
    this.password = '',
    this.hdQuality = true,
    this.useCustomRtsp = false,
    this.customRtspUrl = '',
    this.thumbnailCaptureSeconds = defaultThumbnailCaptureSeconds,
    this.connectionMode = ConnectionMode.auto,
    this.provider = CameraProvider.v380,
    this.cloudDeviceId = '',
    this.cloudSignalConfig = '',
    this.coverImageUrl = '',
  });

  bool get isV380 => provider == CameraProvider.v380;
  bool get isIcam365 => provider == CameraProvider.icam365;

  CameraConfig copyWith({
    String? id,
    String? name,
    String? ip,
    int? port,
    int? deviceId,
    String? mac,
    String? username,
    String? password,
    bool? hdQuality,
    bool? useCustomRtsp,
    String? customRtspUrl,
    int? thumbnailCaptureSeconds,
    ConnectionMode? connectionMode,
    CameraProvider? provider,
    String? cloudDeviceId,
    String? cloudSignalConfig,
    String? coverImageUrl,
  }) {
    return CameraConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      deviceId: deviceId ?? this.deviceId,
      mac: mac ?? this.mac,
      username: username ?? this.username,
      password: password ?? this.password,
      hdQuality: hdQuality ?? this.hdQuality,
      useCustomRtsp: useCustomRtsp ?? this.useCustomRtsp,
      customRtspUrl: customRtspUrl ?? this.customRtspUrl,
      thumbnailCaptureSeconds:
          thumbnailCaptureSeconds ?? this.thumbnailCaptureSeconds,
      connectionMode: connectionMode ?? this.connectionMode,
      provider: provider ?? this.provider,
      cloudDeviceId: cloudDeviceId ?? this.cloudDeviceId,
      cloudSignalConfig: cloudSignalConfig ?? this.cloudSignalConfig,
      coverImageUrl: coverImageUrl ?? this.coverImageUrl,
    );
  }

  Map<String, dynamic> toJson({bool includeSecret = true}) {
    return {
      'id': id,
      'name': name,
      'provider': provider.name,
      'ip': ip,
      'port': port,
      'deviceId': deviceId,
      'mac': mac,
      'username': username,
      'password': includeSecret ? password : '',
      'hdQuality': hdQuality,
      'useCustomRtsp': useCustomRtsp,
      'customRtspUrl': customRtspUrl,
      'thumbnailCaptureSeconds': thumbnailCaptureSeconds,
      'connectionMode': connectionMode.name,
      if (cloudDeviceId.isNotEmpty) 'cloudDeviceId': cloudDeviceId,
      if (includeSecret && cloudSignalConfig.isNotEmpty)
        'cloudSignalConfig': cloudSignalConfig,
      if (coverImageUrl.isNotEmpty) 'coverImageUrl': coverImageUrl,
    };
  }

  factory CameraConfig.fromJson(Map<String, dynamic> json) {
    final rawThumbSec = (json['thumbnailCaptureSeconds'] as num?)?.toInt();
    final thumbSec = (rawThumbSec ?? defaultThumbnailCaptureSeconds).clamp(
      minThumbnailCaptureSeconds,
      maxThumbnailCaptureSeconds,
    );
    final rawMode = json['connectionMode'] as String?;
    final mode = ConnectionMode.values.firstWhere(
      (m) => m.name == rawMode,
      orElse: () => ConnectionMode.auto,
    );
    final rawProvider = (json['provider'] as String?)?.trim().toLowerCase();
    final provider = CameraProvider.values.firstWhere(
      (p) => p.name.toLowerCase() == rawProvider,
      orElse: () => CameraProvider.v380,
    );
    return CameraConfig(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Kamera CCTV',
      ip: json['ip'] as String? ?? '',
      port: (json['port'] as num?)?.toInt() ??
          (provider == CameraProvider.icam365 ? 9000 : 8800),
      deviceId: (json['deviceId'] as num?)?.toInt() ?? 0,
      mac: json['mac'] as String? ?? '',
      username: json['username'] as String? ?? 'admin',
      password: json['password'] as String? ?? '',
      hdQuality: json['hdQuality'] as bool? ?? true,
      useCustomRtsp: json['useCustomRtsp'] as bool? ?? false,
      customRtspUrl: json['customRtspUrl'] as String? ?? '',
      thumbnailCaptureSeconds: thumbSec,
      connectionMode: mode,
      provider: provider,
      cloudDeviceId: (json['cloudDeviceId'] as String? ?? '').trim(),
      cloudSignalConfig: (json['cloudSignalConfig'] as String? ?? '').trim(),
      coverImageUrl: (json['coverImageUrl'] as String? ?? '').trim(),
    );
  }

  static List<CameraConfig> defaultCameras() {
    return EnvConfig.defaultCameras();
  }
}

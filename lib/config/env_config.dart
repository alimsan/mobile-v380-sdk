import '../models/camera_config.dart';

class EnvConfig {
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
    ),
  ];

  static List<CameraConfig> defaultCameras() {
    final result = <CameraConfig>[];
    for (final slot in _compileTimeSlots) {
      final cam = _buildCamera(slot);
      if (cam != null) result.add(cam);
    }
    return result;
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
        ),
      );
      if (cam != null) result.add(cam);
    }
    return result;
  }

  static CameraConfig? _buildCamera(_EnvSlot slot) {
    final ip = slot.ip.trim();
    final deviceId = int.tryParse(slot.deviceId.trim()) ?? 0;
    if (ip.isEmpty && deviceId <= 0) return null;

    final port = int.tryParse(slot.port.trim()) ?? 8800;
    final id = slot.id.trim().isNotEmpty
        ? slot.id.trim()
        : (deviceId > 0 ? 'cam_$deviceId' : 'cam_${slot.index}');
    final name =
        slot.name.trim().isNotEmpty ? slot.name.trim() : 'CCTV ${slot.index}';
    final username =
        slot.username.trim().isNotEmpty ? slot.username.trim() : 'admin';
    final hdRaw = slot.hd.trim().toLowerCase();
    final hdQuality = hdRaw.isEmpty ? true : (hdRaw != 'false' && hdRaw != '0');

    return CameraConfig(
      id: id,
      name: name,
      ip: ip,
      port: port > 0 ? port : 8800,
      deviceId: deviceId,
      mac: slot.mac.trim(),
      username: username,
      password: slot.password,
      hdQuality: hdQuality,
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
  });
}

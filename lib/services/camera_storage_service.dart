import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/camera_config.dart';

class CameraStorageService {
  static const String _storageKey = 'v380_cameras_v1';

  Future<List<CameraConfig>> loadCameras() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      final defaults = CameraConfig.defaultCameras();
      await saveCameras(defaults);
      return defaults;
    }

    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(CameraConfig.fromJson)
          .toList();
    } catch (_) {
      final defaults = CameraConfig.defaultCameras();
      await saveCameras(defaults);
      return defaults;
    }
  }

  Future<void> saveCameras(List<CameraConfig> cameras) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(cameras.map((c) => c.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }
}

import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/camera_starter_config.dart';
import '../models/camera_config.dart';

class CameraStorageService {
  static const String _storageKey = 'v380_cameras_v1';

  final CameraStarterConfigService _starterService;

  CameraStorageService({CameraStarterConfigService? starterService})
      : _starterService = starterService ?? CameraStarterConfigService();

  Future<CameraStarterConfig> loadStarterConfig({AssetBundle? bundle}) {
    return _starterService.loadFromAsset(bundle: bundle);
  }

  Future<List<CameraConfig>> loadCameras({AssetBundle? bundle}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      final defaults = await _buildInitialCameras(bundle: bundle);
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
      final defaults = await _buildInitialCameras(bundle: bundle);
      await saveCameras(defaults);
      return defaults;
    }
  }

  Future<List<CameraConfig>> _buildInitialCameras({AssetBundle? bundle}) async {
    final envCameras = CameraConfig.defaultCameras();
    final starter = await loadStarterConfig(bundle: bundle);
    final merged = List<CameraConfig>.from(envCameras);

    for (final cam in starter.usableCameras) {
      final exists = merged.any((existing) =>
          existing.id == cam.id ||
          (cam.deviceId > 0 && existing.deviceId == cam.deviceId) ||
          (cam.cloudDeviceId.isNotEmpty &&
              existing.cloudDeviceId == cam.cloudDeviceId));
      if (!exists) {
        merged.add(cam);
      }
    }
    return merged;
  }

  Future<void> saveCameras(List<CameraConfig> cameras) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(cameras.map((c) => c.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }
}

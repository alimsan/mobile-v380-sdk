import 'package:flutter/foundation.dart';
import '../models/camera_config.dart';
import '../models/discovered_device.dart';
import '../protocol/v380_discovery.dart';
import '../services/camera_storage_service.dart';

class CameraListController extends ChangeNotifier {
  final CameraStorageService _storage = CameraStorageService();
  List<CameraConfig> _cameras = [];
  bool _loading = true;
  bool _scanning = false;
  List<DiscoveredDevice> _discoveredDevices = [];

  List<CameraConfig> get cameras => List.unmodifiable(_cameras);
  bool get isLoading => _loading;
  bool get isScanning => _scanning;
  List<DiscoveredDevice> get discoveredDevices =>
      List.unmodifiable(_discoveredDevices);

  Future<void> init() async {
    _loading = true;
    notifyListeners();
    _cameras = List<CameraConfig>.from(await _storage.loadCameras());
    _loading = false;
    notifyListeners();
  }

  Future<void> addOrUpdateCamera(CameraConfig config) async {
    final idx = _cameras.indexWhere((c) => c.id == config.id);
    if (idx >= 0) {
      _cameras[idx] = config;
    } else {
      _cameras.add(config);
    }
    await _storage.saveCameras(_cameras);
    notifyListeners();
  }

  Future<void> removeCamera(String id) async {
    _cameras.removeWhere((c) => c.id == id);
    await _storage.saveCameras(_cameras);
    notifyListeners();
  }

  Future<List<DiscoveredDevice>> scanLan() async {
    _scanning = true;
    notifyListeners();
    try {
      final knownIps = _cameras.map((c) => c.ip).where((ip) => ip.isNotEmpty).toList();
      final devices = await V380Discovery.discover(extraUnicastIps: knownIps);
      _discoveredDevices = devices;

      // Auto-sync IP if a known camera's MAC or Device ID moved to a new DHCP IP
      bool changed = false;
      for (final dev in devices) {
        final idx = _cameras.indexWhere(
          (c) =>
              (c.mac.isNotEmpty &&
                  dev.mac.isNotEmpty &&
                  c.mac.toLowerCase() == dev.mac.toLowerCase()) ||
              (c.deviceId != 0 && c.deviceId == dev.deviceId),
        );
        if (idx >= 0 && _cameras[idx].ip != dev.ip) {
          _cameras[idx] = _cameras[idx].copyWith(ip: dev.ip, port: dev.port);
          changed = true;
        }
      }
      if (changed) {
        await _storage.saveCameras(_cameras);
      }
      return devices;
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  CameraConfig? findMatchingCamera(DiscoveredDevice device) {
    for (final c in _cameras) {
      if ((c.mac.isNotEmpty &&
              device.mac.isNotEmpty &&
              c.mac.toLowerCase() == device.mac.toLowerCase()) ||
          (c.deviceId != 0 && c.deviceId == device.deviceId)) {
        return c;
      }
    }
    return null;
  }
}

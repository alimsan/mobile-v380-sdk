import 'package:flutter/foundation.dart';
import '../config/camera_starter_config.dart';
import '../config/env_config.dart';
import '../icam365/icam365_cloud_client.dart';
import '../icam365/icam365_models.dart';
import '../icam365/icam365_session_storage.dart';
import '../models/camera_config.dart';
import '../models/discovered_device.dart';
import '../protocol/v380_discovery.dart';
import '../services/camera_storage_service.dart';

class CameraListController extends ChangeNotifier {
  final CameraStorageService _storage;
  final Icam365SessionStorage _icamSessionStorage;
  final Icam365CloudClient? _injectedCloudClient;

  List<CameraConfig> _cameras = [];
  CameraStarterConfig _starterConfig = CameraStarterConfig.empty;
  Icam365EnvConfig _icamEnv = Icam365EnvConfig.empty;
  Icam365CloudSession? _cloudSession;

  bool _loading = true;
  bool _scanning = false;
  bool _cloudSyncing = false;
  String? _cloudError;
  List<DiscoveredDevice> _discoveredDevices = [];

  CameraListController({
    CameraStorageService? storage,
    Icam365SessionStorage? icamSessionStorage,
    Icam365CloudClient? cloudClient,
  })  : _storage = storage ?? CameraStorageService(),
        _icamSessionStorage = icamSessionStorage ?? Icam365SessionStorage(),
        _injectedCloudClient = cloudClient;

  List<CameraConfig> get cameras => List.unmodifiable(_cameras);
  CameraStarterConfig get starterConfig => _starterConfig;
  Icam365CloudSession? get cloudSession => _cloudSession;
  bool get isLoading => _loading;
  bool get isScanning => _scanning;
  bool get isCloudSyncing => _cloudSyncing;
  String? get cloudError => _cloudError;
  bool get isIcamCloudAuthenticated =>
      _cloudSession != null && _cloudSession!.isValid;
  bool get hasIcamEnvConfig =>
      isIcamCloudAuthenticated || _icamEnv.isConfigured;
  List<DiscoveredDevice> get discoveredDevices =>
      List.unmodifiable(_discoveredDevices);

  Icam365CloudClient get _cloudClient {
    return _injectedCloudClient ??
        Icam365CloudClient(
          apiBaseUrl: _cloudSession?.apiBaseUrl ?? _icamEnv.apiBaseUrl,
          openApiBaseUrl:
              _cloudSession?.openApiBaseUrl ?? _icamEnv.openApiBaseUrl,
        );
  }

  Future<void> init({bool autoSyncFromEnv = true}) async {
    _loading = true;
    notifyListeners();
    _icamEnv = EnvConfig.icam365Config();
    _starterConfig = await _storage.loadStarterConfig();
    _cameras = List<CameraConfig>.from(await _storage.loadCameras());
    _cloudSession = await _icamSessionStorage.loadSession();

    if (_cloudSession == null && _icamEnv.hasToken) {
      _cloudSession = Icam365CloudSession(
        email: _icamEnv.email,
        token: _icamEnv.token,
        apiBaseUrl: _icamEnv.apiBaseUrl,
        openApiBaseUrl: _icamEnv.openApiBaseUrl,
      );
    }

    _loading = false;
    notifyListeners();

    if (autoSyncFromEnv &&
        _cloudSession == null &&
        _icamEnv.hasCredentials &&
        _icamEnv.password.isNotEmpty) {
      await loginIcam365(_icamEnv.email, _icamEnv.password);
    } else if (autoSyncFromEnv &&
        isIcamCloudAuthenticated &&
        !_cameras.any((c) => c.isIcam365)) {
      await syncIcam365Cameras();
    }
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

  Future<String?> loginIcam365(String email, String password) async {
    _cloudSyncing = true;
    _cloudError = null;
    notifyListeners();
    try {
      final session = await _cloudClient.login(
        email: email,
        password: password,
      );
      _cloudSession = session;
      await _icamSessionStorage.saveSession(session);
      await _syncIcam365Internal(session.token);
      return null;
    } catch (e) {
      _cloudError = e.toString();
      return _cloudError;
    } finally {
      _cloudSyncing = false;
      notifyListeners();
    }
  }

  Future<String?> loginIcam365WithToken(String token, {String email = ''}) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) return 'Token tidak boleh kosong.';
    _cloudSyncing = true;
    _cloudError = null;
    notifyListeners();
    try {
      final session = Icam365CloudSession(
        email: email.trim(),
        token: cleanToken,
        apiBaseUrl: _icamEnv.apiBaseUrl,
        openApiBaseUrl: _icamEnv.openApiBaseUrl,
        updatedAt: DateTime.now(),
      );
      _cloudSession = session;
      await _icamSessionStorage.saveSession(session);
      await _syncIcam365Internal(cleanToken);
      return null;
    } catch (e) {
      _cloudError = e.toString();
      return _cloudError;
    } finally {
      _cloudSyncing = false;
      notifyListeners();
    }
  }

  Future<String?> syncIcam365Cameras() async {
    final token = _cloudSession?.token ?? '';
    if (token.isEmpty) return 'Belum login iCam365 Cloud.';
    _cloudSyncing = true;
    _cloudError = null;
    notifyListeners();
    try {
      await _syncIcam365Internal(token);
      return null;
    } on Icam365CloudException catch (e) {
      if (e.isAuthError) {
        final email = (_cloudSession?.email.isNotEmpty == true)
            ? _cloudSession!.email
            : _icamEnv.email;
        final pwd = (_cloudSession?.accountPassword.isNotEmpty == true)
            ? _cloudSession!.accountPassword
            : _icamEnv.password;
        if (email.isNotEmpty && pwd.isNotEmpty) {
          try {
            final newSession = await _cloudClient.login(
              email: email,
              password: pwd,
            );
            _cloudSession = newSession;
            await _icamSessionStorage.saveSession(newSession);
            await _syncIcam365Internal(newSession.token);
            return null;
          } catch (reloginErr) {
            _cloudError = reloginErr.toString();
            return _cloudError;
          }
        }
      }
      _cloudError = e.toString();
      return _cloudError;
    } catch (e) {
      _cloudError = e.toString();
      return _cloudError;
    } finally {
      _cloudSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _syncIcam365Internal(String token) async {
    final devices = await _cloudClient.fetchDevices(token: token);
    bool changed = false;

    for (final dev in devices) {
      var password = dev.password;
      var signalCfg = dev.tgwebrtc2;
      try {
        final fresh = await _cloudClient.fetchDeviceConnection(
          token: token,
          deviceUuid: dev.uuid,
        );
        if (fresh != null) {
          if (fresh.password.isNotEmpty) password = fresh.password;
          if (fresh.tgwebrtc2.isNotEmpty) signalCfg = fresh.tgwebrtc2;
        }
      } catch (_) {}

      final hint = _starterConfig.findNetworkHint(
        cloudDeviceId: dev.uuid,
        name: dev.name,
      );

      final existingIdx = _cameras.indexWhere(
        (c) => c.isIcam365 && c.cloudDeviceId == dev.uuid,
      );

      if (existingIdx >= 0) {
        final cur = _cameras[existingIdx];
        _cameras[existingIdx] = cur.copyWith(
          password: password.isNotEmpty ? password : cur.password,
          cloudSignalConfig:
              signalCfg.isNotEmpty ? signalCfg : cur.cloudSignalConfig,
          coverImageUrl:
              dev.imagePath.isNotEmpty ? dev.imagePath : cur.coverImageUrl,
          ip: cur.ip.isNotEmpty ? cur.ip : (hint?.ip ?? ''),
          mac: cur.mac.isNotEmpty ? cur.mac : (hint?.mac ?? ''),
        );
        changed = true;
      } else {
        _cameras.add(
          CameraConfig(
            id: 'icam_${dev.uuid}',
            name: dev.name,
            ip: hint?.ip ?? '',
            port: hint?.port ?? 9000,
            deviceId: 0,
            mac: hint?.mac ?? '',
            username: 'admin',
            password: password,
            hdQuality: true,
            thumbnailCaptureSeconds:
                _starterConfig.defaults.thumbnailCaptureSeconds,
            connectionMode: _starterConfig.defaults.connectionMode,
            provider: CameraProvider.icam365,
            cloudDeviceId: dev.uuid,
            cloudSignalConfig: signalCfg,
            coverImageUrl: dev.imagePath,
          ),
        );
        changed = true;
      }
    }

    if (changed) {
      await _storage.saveCameras(_cameras);
    }
  }

  Future<void> logoutIcam365() async {
    _cloudSession = null;
    _cloudError = null;
    await _icamSessionStorage.clearSession();
    notifyListeners();
  }

  String exportStarterJson({bool includeSecrets = false}) {
    return CameraStarterConfig.exportJson(
      _cameras,
      defaults: _starterConfig.defaults,
      includeSecrets: includeSecrets,
    );
  }

  Future<int> importStarterJson(String rawJson) async {
    final imported = CameraStarterConfig.parseCamerasInput(rawJson);
    for (final cam in imported) {
      final idx = _cameras.indexWhere(
        (c) =>
            c.id == cam.id ||
            (cam.cloudDeviceId.isNotEmpty &&
                c.cloudDeviceId == cam.cloudDeviceId),
      );
      if (idx >= 0) {
        final prev = _cameras[idx];
        _cameras[idx] = cam.copyWith(
          password: cam.password.isNotEmpty ? cam.password : prev.password,
          cloudSignalConfig: cam.cloudSignalConfig.isNotEmpty
              ? cam.cloudSignalConfig
              : prev.cloudSignalConfig,
        );
      } else {
        _cameras.add(cam);
      }
    }
    await _storage.saveCameras(_cameras);
    notifyListeners();
    return imported.length;
  }

  Future<void> resetToStarterJson() async {
    _starterConfig = await _storage.loadStarterConfig();
    final envCams = CameraConfig.defaultCameras();
    final next = List<CameraConfig>.from(envCams);
    for (final cam in _starterConfig.usableCameras) {
      final exists = next.any((e) => e.id == cam.id);
      if (!exists) next.add(cam);
    }
    _cameras = next;
    await _storage.saveCameras(_cameras);
    notifyListeners();
  }

  Future<List<DiscoveredDevice>> scanLan() async {
    _scanning = true;
    notifyListeners();
    try {
      final knownIps =
          _cameras.map((c) => c.ip).where((ip) => ip.isNotEmpty).toList();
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

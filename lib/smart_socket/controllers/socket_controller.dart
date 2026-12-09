import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/cloud_models.dart';
import '../models/smart_socket.dart';
import '../models/smart_socket_starter_config.dart';
import '../services/cozylife_client.dart';
import '../services/cozylife_cloud_client.dart';
import '../services/cozylife_cloud_tcp_client.dart';
import '../services/cozylife_protocol.dart';
import '../services/cozylife_env_service.dart';
import '../services/lan_scanner_service.dart';
import '../services/socket_storage_service.dart';

/// Mode koneksi aplikasi: otomatis fallback selular, khusus Wi-Fi lokal, atau khusus Cloud.
enum SocketConnectionMode {
  auto,
  localOnly,
  cloudOnly,
}

/// Controller utama untuk menyinkronkan, mengontrol, dan memindai Smart Socket
/// baik melalui jaringan lokal (TCP :5555) maupun CozyLife Cloud (selular).
class SocketController extends ChangeNotifier {
  SocketController({
    required this.client,
    required this.scanner,
    required this.storage,
    CozyLifeCloudClientBase? cloudClient,
    CozyLifeCloudTcpClientBase? cloudTcpClient,
    this.envService,
    this.autoRefreshInterval = const Duration(seconds: 5),
    this.autoRelocateCooldown = const Duration(seconds: 30),
    this.enableAutoRelocate = true,
  })  : _injectedCloudClient = cloudClient,
        _cloudTcpClient = cloudTcpClient ?? CozyLifeCloudTcpClient();

  static const String _cloudSessionStorageKey = 'cozylife_cloud_session_v1';

  final CozyLifeClientBase client;
  final LanScannerService scanner;
  final SocketStorageService storage;
  final CozyLifeCloudClientBase? _injectedCloudClient;
  final CozyLifeCloudTcpClientBase _cloudTcpClient;
  final CozyLifeEnvConfigService? envService;
  final Duration autoRefreshInterval;
  final Duration autoRelocateCooldown;
  final bool enableAutoRelocate;

  final List<SmartSocket> _sockets = [];
  SmartSocketStarterConfig _starterConfig = SmartSocketStarterConfig.fallback();
  CozyLifeEnvConfig _envConfig = CozyLifeEnvConfig.empty;
  CozyLifeCloudClientBase? _cloudClient;
  CloudAuthSession? _cloudSession;
  SocketConnectionMode _connectionMode = SocketConnectionMode.auto;
  Timer? _autoRefreshTimer;
  DateTime? _lastAutoRelocateAt;
  bool _isDisposed = false;
  bool _isInitialized = false;
  bool _isRefreshingAll = false;
  bool _isScanning = false;
  bool _isRelocating = false;
  bool _isCloudSyncing = false;
  bool _autoRefreshEnabled = true;
  int _scanScanned = 0;
  int _scanTotal = 254;
  String? _lastGlobalMessage;
  String? _cloudError;

  List<SmartSocket> get sockets => List.unmodifiable(_sockets);
  SmartSocketStarterConfig get starterConfig => _starterConfig;
  CozyLifeEnvConfig get envConfig => _envConfig;
  CloudAuthSession? get cloudSession => _cloudSession;
  SocketConnectionMode get connectionMode => _connectionMode;
  bool get isCloudAuthenticated =>
      _cloudSession != null && _cloudSession!.token.isNotEmpty;
  bool get hasCloudConfig => isCloudAuthenticated || _envConfig.isConfigured;
  bool get isInitialized => _isInitialized;
  bool get isRefreshingAll => _isRefreshingAll;
  bool get isScanning => _isScanning;
  bool get isRelocating => _isRelocating;
  bool get isCloudSyncing => _isCloudSyncing;
  bool get autoRefreshEnabled => _autoRefreshEnabled;
  int get scanScanned => _scanScanned;
  int get scanTotal => _scanTotal;
  String? get lastGlobalMessage => _lastGlobalMessage;
  String? get cloudError => _cloudError;

  int get onlineCount => _sockets.where((s) => s.isOnline).length;
  int get activeCount => _sockets.where((s) => s.isOnline && s.isOn).length;
  int get totalPowerWatts => _sockets
      .where((s) => s.isOnline)
      .fold<int>(0, (sum, s) => sum + (s.powerWatts ?? 0));

  CozyLifeCloudClientBase get _activeCloudClient {
    return _cloudClient ??= (_injectedCloudClient ??
        CozyLifeCloudHttpClient(baseUrl: _envConfig.apiBaseUrl));
  }

  Future<void> initialize({bool startTimer = true}) async {
    if (envService != null) {
      _envConfig = await envService!.load();
    }
    _cloudClient ??= _injectedCloudClient ??
        CozyLifeCloudHttpClient(baseUrl: _envConfig.apiBaseUrl);

    await _restoreCloudSession();
    _starterConfig = await _storageLoadStarter();
    final loaded = await storage.loadSockets();
    if (_isDisposed) return;

    _sockets
      ..clear()
      ..addAll(loaded);
    _isInitialized = true;
    _safeNotify();

    await refreshAll();
    if (startTimer && !_isDisposed) {
      _startAutoRefreshTimer();
    }
  }

  Future<void> _restoreCloudSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cloudSessionStorageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final session = CloudAuthSession.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (session.token.isNotEmpty) {
            _cloudSession = session;
            return;
          }
        }
      }
    } catch (_) {
      // Abaikan sesi rusak; akan login ulang jika dibutuhkan.
    }

    if (_envConfig.hasToken) {
      _cloudSession = CloudAuthSession(
        uid: 0,
        token: _envConfig.token.trim(),
        email: _envConfig.email.trim().isEmpty ? null : _envConfig.email.trim(),
      );
    }
  }

  Future<void> _persistCloudSession(CloudAuthSession? session) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (session == null) {
        await prefs.remove(_cloudSessionStorageKey);
      } else {
        await prefs.setString(
          _cloudSessionStorageKey,
          jsonEncode(session.toJson()),
        );
      }
    } catch (_) {
      // Abaikan kegagalan persistensi sesi.
    }
  }

  void setConnectionMode(SocketConnectionMode mode) {
    if (_connectionMode == mode) return;
    _connectionMode = mode;
    _safeNotify();
    if (mode == SocketConnectionMode.cloudOnly) {
      unawaited(refreshFromCloud());
    } else {
      unawaited(refreshAll());
    }
  }

  void setAutoRefresh(bool enabled) {
    if (_autoRefreshEnabled == enabled) return;
    _autoRefreshEnabled = enabled;
    if (enabled) {
      _startAutoRefreshTimer();
    } else {
      _autoRefreshTimer?.cancel();
      _autoRefreshTimer = null;
    }
    _safeNotify();
  }

  void _startAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    if (!_autoRefreshEnabled || _isDisposed) return;
    _autoRefreshTimer = Timer.periodic(autoRefreshInterval, (_) {
      if (_isScanning ||
          _isRelocating ||
          _isCloudSyncing ||
          _isRefreshingAll ||
          !_autoRefreshEnabled) {
        return;
      }
      unawaited(refreshAll(silent: true));
    });
  }

  /// Memastikan token Cloud tersedia (login otomatis dengan `.env` bila tersedia).
  Future<String?> ensureCloudToken({bool forceRelogin = false}) async {
    if (!forceRelogin && isCloudAuthenticated) {
      return _cloudSession!.token;
    }

    if (_envConfig.hasCredentials) {
      final session = await _activeCloudClient.login(
        email: _envConfig.email,
        password: _envConfig.password,
        countryCode: _envConfig.countryCode,
        imei: _envConfig.imei,
      );
      _cloudSession = session;
      _cloudError = null;
      await _persistCloudSession(session);
      _safeNotify();
      return session.token;
    }

    if (!forceRelogin && _envConfig.hasToken) {
      final session = CloudAuthSession(uid: 0, token: _envConfig.token.trim());
      _cloudSession = session;
      return session.token;
    }

    return null;
  }

  Future<String?> loginCloud({
    required String email,
    required String password,
  }) async {
    _isCloudSyncing = true;
    _cloudError = null;
    _safeNotify();

    try {
      final session = await _activeCloudClient.login(
        email: email.trim(),
        password: password,
        countryCode: _envConfig.countryCode,
        imei: _envConfig.imei,
      );
      _cloudSession = session;
      await _persistCloudSession(session);
      _isCloudSyncing = false;
      _safeNotify();
      await refreshFromCloud();
      return null;
    } catch (err) {
      _cloudError = err.toString();
      _isCloudSyncing = false;
      _safeNotify();
      return _cloudError;
    }
  }

  Future<String?> setCloudToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return 'Token tidak boleh kosong.';

    final session = CloudAuthSession(uid: 0, token: trimmed);
    _cloudSession = session;
    _cloudError = null;
    await _persistCloudSession(session);
    _safeNotify();
    return refreshFromCloud();
  }

  Future<void> logoutCloud() async {
    _cloudSession = null;
    _cloudError = null;
    await _persistCloudSession(null);
    _safeNotify();
  }

  Future<void> refreshAll({
    bool silent = false,
    bool allowAutoRelocate = true,
  }) async {
    if (_connectionMode == SocketConnectionMode.cloudOnly) {
      if (_sockets.isEmpty && !hasCloudConfig) return;
      await refreshFromCloud(silent: silent);
      return;
    }

    // Pada background auto-refresh di mode Auto, jika perangkat sudah berjalan lewat Cloud
    // (jaringan selular), tetap perbarui via Cloud agar tidak mereset kartu ke Offline lokal tiap 5 dtk.
    final currentlyOnCloud = _sockets.any((s) => s.dataSource == 'cloud') &&
        !_sockets.any((s) => s.isOnline && s.dataSource == 'local');
    if (silent &&
        _connectionMode == SocketConnectionMode.auto &&
        currentlyOnCloud &&
        hasCloudConfig) {
      await refreshFromCloud(silent: true);
      return;
    }

    if (_isRefreshingAll) return;

    if (_sockets.isEmpty) {
      if (_connectionMode == SocketConnectionMode.auto && hasCloudConfig) {
        await refreshFromCloud(silent: silent);
      }
      return;
    }

    _isRefreshingAll = true;
    if (!silent) {
      _lastGlobalMessage = null;
      _safeNotify();
    }

    try {
      final ids = _sockets.map((s) => s.id).toList(growable: false);
      await Future.wait(ids.map((id) => refreshSocket(id, skipIfBusy: true)));
    } finally {
      _isRefreshingAll = false;
      _safeNotify();
    }

    if (_isDisposed || _connectionMode == SocketConnectionMode.cloudOnly) return;

    // Jika mode Auto & seluruh soket gagal dijangkau secara lokal sementara Cloud siap,
    // langsung fallback ke CozyLife Cloud (skenario jaringan selular 4G/5G).
    final anyLocalOnline = _sockets.any((s) => s.isOnline);
    if (_connectionMode == SocketConnectionMode.auto &&
        !anyLocalOnline &&
        hasCloudConfig) {
      await refreshFromCloud(silent: silent);
      return;
    }

    if (!allowAutoRelocate || !enableAutoRelocate) return;
    if (!_starterConfig.network.autoRelocateByMac ||
        _isScanning ||
        _isRelocating) {
      return;
    }

    final hasOfflineTrackable = _sockets.any(
      (s) => !s.isOnline && (s.mac != null || s.did != null),
    );
    if (!hasOfflineTrackable) return;

    final now = DateTime.now();
    final cooldownPassed = _lastAutoRelocateAt == null ||
        now.difference(_lastAutoRelocateAt!) >= autoRelocateCooldown;

    if (!silent || cooldownPassed) {
      await relocateOfflineSockets(silent: silent);
    }
  }

  Future<void> refreshSocket(String id, {bool skipIfBusy = false}) async {
    final index = _indexOfId(id);
    if (index < 0) return;
    final current = _sockets[index];
    if (skipIfBusy && current.isBusy) return;

    try {
      var updated = current;
      var configChanged = false;

      if (!updated.isOnline ||
          updated.dataSource != 'local' ||
          updated.pid == null ||
          updated.did == null ||
          updated.mac == null ||
          updated.rssi == null) {
        final info = await client.fetchInfo(updated.ip, port: updated.port);

        if (!_matchesIdentity(updated, info)) {
          await _handleIdentityMismatch(updated, info);
          return;
        }

        final normalizedMac = SmartSocket.normalizeMac(info.mac);
        updated = updated.copyWith(
          did: info.did.isNotEmpty ? info.did : updated.did,
          pid: info.pid.isNotEmpty ? info.pid : updated.pid,
          dtp: info.dtp.isNotEmpty ? info.dtp : updated.dtp,
          mac: normalizedMac ?? updated.mac,
          firmwareVersion: info.sv ?? updated.firmwareVersion,
          rssi: info.rssi ?? updated.rssi,
        );
        configChanged = true;
      }

      final includeMetering = updated.pid == null ||
          updated.pid == '2MWESf' ||
          updated.hasMeteringData;
      final state = await client.queryState(
        updated.ip,
        port: updated.port,
        includeMetering: includeMetering,
      );

      updated = updated.copyWith(
        isOn: state.isOn,
        isOnline: true,
        dataSource: 'local',
        powerWatts: state.powerWatts ?? updated.powerWatts,
        voltageVolts: state.voltageVolts ?? updated.voltageVolts,
        currentMa: state.currentMa ?? updated.currentMa,
        energyWh: state.energyWh ?? updated.energyWh,
        totalEnergyRaw: state.totalEnergyRaw ?? updated.totalEnergyRaw,
        lastUpdated: DateTime.now(),
        lastError: null,
      );

      if (_connectionMode == SocketConnectionMode.cloudOnly) return;

      _replaceSocket(id, updated);
      if (configChanged) {
        await storage.saveSockets(_sockets);
      }
    } catch (err) {
      if (_connectionMode == SocketConnectionMode.cloudOnly) return;
      final latest = _findById(id);
      if (latest != null) {
        _replaceSocket(
          id,
          latest.copyWith(
            isOnline: false,
            lastError: err.toString(),
          ),
        );
      }
    }
  }

  /// Menyinkronkan daftar perangkat, status online, log ON/OFF, dan statistik kWh
  /// melalui CozyLife Cloud API (`/api/v2/app/device_with_group/list` & `app/stat/device`).
  Future<String?> refreshFromCloud({bool silent = false}) async {
    if (_isCloudSyncing) return null;
    _isCloudSyncing = true;
    if (!silent) {
      _cloudError = null;
      _safeNotify();
    }

    try {
      Future<T> runWithAuth<T>(Future<T> Function(String token) action) async {
        final token = await ensureCloudToken();
        if (token == null || token.isEmpty) {
          throw const CozyLifeCloudException(
            'Belum login CozyLife Cloud. Atur di .env atau tombol Cloud.',
            isAuthError: true,
          );
        }
        try {
          return await action(token);
        } on CozyLifeCloudException catch (e) {
          if (e.isAuthError && _envConfig.hasCredentials) {
            final freshToken = await ensureCloudToken(forceRelogin: true);
            if (freshToken != null && freshToken.isNotEmpty) {
              return await action(freshToken);
            }
          }
          rethrow;
        }
      }

      final cloudDevices = await runWithAuth(
        (token) => _activeCloudClient.fetchDeviceList(token),
      );
      final activeToken = _cloudSession?.token ?? '';

      var listChanged = false;
      for (final cloudDev in cloudDevices) {
        final did = cloudDev.deviceId.trim();
        if (did.isEmpty) continue;

        final macFromDid = did.length >= 12
            ? SmartSocket.normalizeMac(did.substring(did.length - 12))
            : null;
        final existingIdx = _sockets.indexWhere(
          (s) => s.did == did || s.id == did,
        );

        if (existingIdx >= 0) {
          final existing = _sockets[existingIdx];
          final updated = existing.copyWith(
            did: did,
            pid: cloudDev.productId.isNotEmpty
                ? cloudDev.productId
                : existing.pid,
            modelName: cloudDev.modelName.isNotEmpty
                ? cloudDev.modelName
                : existing.modelName,
            firmwareVersion: cloudDev.firmwareVersion ?? existing.firmwareVersion,
            deviceKey: cloudDev.deviceKey ?? existing.deviceKey,
            cloudHost: cloudDev.cloudIp ?? existing.cloudHost,
            cloudPort: cloudDev.cloudPort ?? existing.cloudPort,
            isOnline: cloudDev.isOnline,
            dataSource: 'cloud',
            lastUpdated: DateTime.now(),
            lastError: cloudDev.isOnline
                ? null
                : 'Offline di CozyLife Cloud.',
          );
          if (existing.deviceKey != updated.deviceKey ||
              existing.cloudHost != updated.cloudHost ||
              existing.cloudPort != updated.cloudPort) {
            listChanged = true;
          }
          _sockets[existingIdx] = updated;
        } else {
          _sockets.add(
            SmartSocket(
              id: did,
              name: cloudDev.deviceName.isNotEmpty
                  ? cloudDev.deviceName
                  : 'Socket ${did.substring(did.length - 4)}',
              ip: _starterConfig.network.subnetPrefix.isNotEmpty
                  ? '${_starterConfig.network.subnetPrefix}.0'
                  : '192.168.1.0',
              mac: macFromDid,
              did: did,
              pid: cloudDev.productId.isNotEmpty ? cloudDev.productId : null,
              modelName: cloudDev.modelName.isNotEmpty
                  ? cloudDev.modelName
                  : null,
              firmwareVersion: cloudDev.firmwareVersion,
              deviceKey: cloudDev.deviceKey,
              cloudHost: cloudDev.cloudIp,
              cloudPort: cloudDev.cloudPort,
              isOnline: cloudDev.isOnline,
              dataSource: 'cloud',
              lastUpdated: DateTime.now(),
            ),
          );
          listChanged = true;
        }
      }

      if (listChanged) {
        await storage.saveSockets(_sockets);
      }
      _safeNotify();

      // Ambil live status/watt via 1 koneksi TCP Relay per (host:port) dan statistik kWh secara paralel.
      if (activeToken.isNotEmpty) {
        final trackable = _sockets
            .where((s) => s.did != null && s.did!.isNotEmpty)
            .toList(growable: false);

        final relayStatesFuture = _queryGroupedCloudRelayStates(
          token: activeToken,
          sockets: trackable,
        );
        final statsByDidFuture = _fetchGroupedCloudStats(
          token: activeToken,
          sockets: trackable,
        );

        final relayStates = await relayStatesFuture;
        final statsByDid = await statsByDidFuture;

        await Future.wait(
          trackable.map(
            (socket) => _applyCloudTelemetry(
              token: activeToken,
              socket: socket,
              liveState: relayStates[socket.did!],
              stats: statsByDid[socket.did!],
            ),
          ),
        );
      }

      _cloudError = null;
      return null;
    } catch (err) {
      _cloudError = err.toString();
      return _cloudError;
    } finally {
      _isCloudSyncing = false;
      _safeNotify();
    }
  }

  Future<Map<String, CozyLifeSocketState>> _queryGroupedCloudRelayStates({
    required String token,
    required List<SmartSocket> sockets,
  }) async {
    final grouped = <String, ({String host, int port, List<CloudRelayDeviceTarget> targets})>{};
    for (final s in sockets) {
      final did = s.did;
      final key = s.deviceKey;
      final host = s.cloudHost;
      final port = s.cloudPort;
      if (!s.isOnline ||
          did == null ||
          did.isEmpty ||
          key == null ||
          host == null ||
          port == null) {
        continue;
      }
      final groupKey = '$host:$port';
      final bucket = grouped.putIfAbsent(
        groupKey,
        () => (host: host, port: port, targets: <CloudRelayDeviceTarget>[]),
      );
      bucket.targets.add(
        CloudRelayDeviceTarget(
          deviceId: did,
          deviceKey: key,
          includeMetering:
              s.pid == null || s.pid == '2MWESf' || s.hasMeteringData,
        ),
      );
    }

    if (grouped.isEmpty) return const <String, CozyLifeSocketState>{};

    final merged = <String, CozyLifeSocketState>{};
    await Future.wait(
      grouped.values.map((group) async {
        try {
          final states = await _cloudTcpClient.queryDevicesOnRelay(
            host: group.host,
            port: group.port,
            targets: group.targets,
            token: token,
          );
          merged.addAll(states);
        } catch (_) {
          // Abaikan error grup; fallback ke fetchSwitchLogs per soket.
        }
      }),
    );
    return merged;
  }

  Future<Map<String, DeviceEnergyStats>> _fetchGroupedCloudStats({
    required String token,
    required List<SmartSocket> sockets,
  }) async {
    final out = <String, DeviceEnergyStats>{};
    await Future.wait(
      sockets.map((socket) async {
        final did = socket.did;
        if (did == null || did.isEmpty) return;
        try {
          out[did] = await _activeCloudClient.fetchDeviceStats(
            token: token,
            deviceId: did,
            offsetHours: _envConfig.offsetHours,
          );
        } catch (_) {
          // Statistik opsional; tidak menggagalkan sinkronisasi utama.
        }
      }),
    );
    return out;
  }

  Future<void> _applyCloudTelemetry({
    required String token,
    required SmartSocket socket,
    CozyLifeSocketState? liveState,
    DeviceEnergyStats? stats,
  }) async {
    final did = socket.did;
    if (did == null || did.isEmpty) return;

    List<DpidLogEntry>? logs;
    if (liveState == null) {
      try {
        logs = await _activeCloudClient.fetchSwitchLogs(
          token: token,
          deviceId: did,
          page: 1,
          pageCount: 1,
        );
      } catch (_) {
        logs = null;
      }
    }

    final latest = _findById(socket.id);
    if (latest == null) return;

    final latestSwitchOn = liveState?.isOn ??
        ((logs != null && logs.isNotEmpty)
            ? logs.first.isSwitchOn
            : latest.isOn);

    final liveVolt = liveState?.voltageVolts;
    final resolvedVolt = (liveVolt != null && liveVolt > 0)
        ? liveVolt
        : (latest.voltageVolts ?? liveVolt);

    _replaceSocket(
      socket.id,
      latest.copyWith(
        isOn: latestSwitchOn,
        powerWatts: liveState?.powerWatts ?? latest.powerWatts,
        voltageVolts: resolvedVolt,
        currentMa: liveState?.currentMa ?? latest.currentMa,
        energyStats: stats ?? latest.energyStats,
        energyWh: liveState?.energyWh ?? stats?.todayWh ?? latest.energyWh,
        totalEnergyRaw: liveState?.totalEnergyRaw ?? latest.totalEnergyRaw,
        lastUpdated: DateTime.now(),
      ),
    );
  }

  /// Mengambil detail statistik pemakaian energi (`app/stat/device`) & riwayat switch untuk 1 soket.
  Future<({DeviceEnergyStats? stats, List<DpidLogEntry> logs, String? error})>
      fetchSocketEnergyStats(String socketId) async {
    final socket = _findById(socketId);
    final did = socket?.did;
    if (socket == null || did == null || did.isEmpty) {
      return (
        stats: null,
        logs: const <DpidLogEntry>[],
        error: 'Device ID (did) belum tersedia untuk soket ini.',
      );
    }

    try {
      final token = await ensureCloudToken();
      if (token == null || token.isEmpty) {
        return (
          stats: null,
          logs: const <DpidLogEntry>[],
          error: 'Silakan login CozyLife Cloud terlebih dahulu.',
        );
      }

      DeviceEnergyStats stats;
      try {
        stats = await _activeCloudClient.fetchDeviceStats(
          token: token,
          deviceId: did,
          offsetHours: _envConfig.offsetHours,
        );
      } on CozyLifeCloudException catch (e) {
        if (e.isAuthError && _envConfig.hasCredentials) {
          final fresh = await ensureCloudToken(forceRelogin: true);
          if (fresh == null || fresh.isEmpty) rethrow;
          stats = await _activeCloudClient.fetchDeviceStats(
            token: fresh,
            deviceId: did,
            offsetHours: _envConfig.offsetHours,
          );
        } else {
          rethrow;
        }
      }

      final activeToken = _cloudSession?.token ?? token;
      List<DpidLogEntry> logs = const <DpidLogEntry>[];
      try {
        logs = await _activeCloudClient.fetchSwitchLogs(
          token: activeToken,
          deviceId: did,
          page: 1,
          pageCount: 8,
        );
      } catch (_) {
        logs = const <DpidLogEntry>[];
      }

      final latest = _findById(socketId);
      if (latest != null) {
        _replaceSocket(
          socketId,
          latest.copyWith(
            energyStats: stats,
            energyWh: stats.todayWh,
          ),
        );
      }

      return (stats: stats, logs: logs, error: null);
    } catch (err) {
      return (
        stats: socket.energyStats,
        logs: const <DpidLogEntry>[],
        error: err.toString(),
      );
    }
  }

  /// Melacak IP baru untuk socket offline menggunakan MAC/DID di jaringan lokal.
  Future<int> relocateOfflineSockets({bool silent = false}) async {
    if (_isRelocating || _isScanning) return 0;

    final offlineTargets = _sockets
        .where((s) => !s.isOnline && (s.mac != null || s.did != null))
        .toList(growable: false);
    if (offlineTargets.isEmpty) return 0;

    _isRelocating = true;
    _lastAutoRelocateAt = DateTime.now();
    _scanScanned = 0;
    _scanTotal = 254;
    if (!silent) {
      _safeNotify();
    } else {
      _safeNotify();
    }

    try {
      final targetMacs = offlineTargets
          .map((s) => SmartSocket.normalizeMac(s.mac))
          .whereType<String>()
          .toSet();
      final targetDids = offlineTargets
          .map((s) => s.did?.trim())
          .whereType<String>()
          .where((d) => d.isNotEmpty)
          .toSet();
      final skipIps = _sockets
          .where((s) => s.isOnline && s.dataSource == 'local')
          .map((s) => s.ip)
          .toSet();

      final prefix = await scanner.detectLocalSubnetPrefix();
      final discovered = await scanner.scanSubnet(
        prefix,
        skipIps: skipIps,
        targetMacs: targetMacs,
        targetDids: targetDids,
        onProgress: (scanned, total) {
          _scanScanned = scanned;
          _scanTotal = total;
          _safeNotify();
        },
      );

      final relocated = _mergeDiscoveredDevices(
        discovered,
        addUnmatched: false,
        relocateOnlyIds: offlineTargets.map((s) => s.id).toSet(),
      );

      if (relocated.updated > 0) {
        await storage.saveSockets(_sockets);
      }
      return relocated.updated;
    } finally {
      _isRelocating = false;
      _safeNotify();
    }
  }

  /// Mengubah status nyala/mati satu soket via Wi-Fi lokal atau CozyLife Cloud Relay (4G).
  /// Mengembalikan pesan error jika gagal.
  Future<String?> toggleSocket(String id, {bool? targetState}) async {
    final current = _findById(id);
    if (current == null || current.isBusy) return null;

    final nextState = targetState ?? !current.isOn;
    _replaceSocket(id, current.copyWith(isBusy: true, lastError: null));

    if (_connectionMode == SocketConnectionMode.cloudOnly ||
        (_connectionMode == SocketConnectionMode.auto &&
            current.dataSource == 'cloud')) {
      return _toggleViaCloud(id, nextState);
    }

    try {
      final includeMetering = current.pid == null ||
          current.pid == '2MWESf' ||
          current.hasMeteringData;
      final newState = await client.setSwitch(
        current.ip,
        nextState,
        port: current.port,
        includeMetering: includeMetering,
      );

      final latest = _findById(id) ?? current;
      _replaceSocket(
        id,
        latest.copyWith(
          isOn: newState.isOn,
          isOnline: true,
          dataSource: 'local',
          isBusy: false,
          powerWatts:
              newState.powerWatts ?? (newState.isOn ? latest.powerWatts : 0),
          voltageVolts: newState.voltageVolts ?? latest.voltageVolts,
          currentMa:
              newState.currentMa ?? (newState.isOn ? latest.currentMa : 0),
          energyWh: newState.energyWh ?? latest.energyWh,
          totalEnergyRaw: newState.totalEnergyRaw ?? latest.totalEnergyRaw,
          lastUpdated: DateTime.now(),
          lastError: null,
        ),
      );
      return null;
    } catch (err) {
      if (_connectionMode == SocketConnectionMode.auto && hasCloudConfig) {
        return _toggleViaCloud(id, nextState);
      }

      final latest = _findById(id) ?? current;
      final message = err.toString();
      _replaceSocket(
        id,
        latest.copyWith(
          isBusy: false,
          isOnline: false,
          lastError: message,
        ),
      );
      return '${latest.name}: $message';
    }
  }

  Future<String?> _toggleViaCloud(String id, bool nextState) async {
    final initial = _findById(id);
    if (initial == null) return null;
    var current = initial;

    try {
      final token = await ensureCloudToken();
      if (token == null || token.isEmpty) {
        throw const CozyLifeCloudException(
          'Silakan login CozyLife Cloud terlebih dahulu untuk kontrol via 4G.',
          isAuthError: true,
        );
      }

      if (current.did == null ||
          current.did!.isEmpty ||
          current.deviceKey == null ||
          current.cloudHost == null ||
          current.cloudPort == null) {
        await refreshFromCloud(silent: true);
        final refreshed = _findById(id);
        if (refreshed == null) return null;
        current = refreshed;
      }

      if (current.did == null ||
          current.did!.isEmpty ||
          current.deviceKey == null ||
          current.cloudHost == null ||
          current.cloudPort == null) {
        throw const CozyLifeClientException(
          'Metadata Cloud (device_key/relay port) tidak ditemukan untuk socket ini.',
        );
      }

      final includeMetering = current.pid == null ||
          current.pid == '2MWESf' ||
          current.hasMeteringData;
      final newState = await _cloudTcpClient.setDeviceSwitch(
        host: current.cloudHost!,
        port: current.cloudPort!,
        deviceId: current.did!,
        deviceKey: current.deviceKey!,
        turnOn: nextState,
        token: _cloudSession?.token ?? token,
        includeMetering: includeMetering,
      );

      final latest = _findById(id) ?? current;
      final liveVolt = newState.voltageVolts;
      final resolvedVolt = (liveVolt != null && liveVolt > 0)
          ? liveVolt
          : (latest.voltageVolts ?? liveVolt);
      _replaceSocket(
        id,
        latest.copyWith(
          isOn: newState.isOn,
          isOnline: true,
          dataSource: 'cloud',
          isBusy: false,
          powerWatts:
              newState.powerWatts ?? (newState.isOn ? latest.powerWatts : 0),
          voltageVolts: resolvedVolt,
          currentMa:
              newState.currentMa ?? (newState.isOn ? latest.currentMa : 0),
          energyWh: newState.energyWh ?? latest.energyWh,
          totalEnergyRaw: newState.totalEnergyRaw ?? latest.totalEnergyRaw,
          lastUpdated: DateTime.now(),
          lastError: null,
        ),
      );
      return null;
    } catch (err) {
      final latest = _findById(id) ?? initial;
      final message = err.toString();
      final isRelayOffline = message.toLowerCase().contains('offline');
      _replaceSocket(
        id,
        latest.copyWith(
          isBusy: false,
          isOnline: isRelayOffline ? false : latest.isOnline,
          lastError: message,
        ),
      );
      return '${latest.name}: $message';
    }
  }

  /// Menyalakan atau mematikan seluruh soket sekaligus.
  Future<int> turnAll(bool turnOn) async {
    final ids = _sockets.map((s) => s.id).toList(growable: false);
    final errors = await Future.wait(
      ids.map((id) => toggleSocket(id, targetState: turnOn)),
    );
    return errors.whereType<String>().length;
  }

  Future<String> detectSubnetPrefix() => scanner.detectLocalSubnetPrefix();

  /// Memindai jaringan lokal, mencocokkan berdasarkan DID/MAC agar nama kustom terjaga.
  Future<({int totalFound, int added, int updated})> scanLan({
    String? subnetPrefix,
  }) async {
    if (_isScanning || _isRelocating) {
      return (totalFound: 0, added: 0, updated: 0);
    }

    _isScanning = true;
    _scanScanned = 0;
    _scanTotal = 254;
    _safeNotify();

    try {
      final prefix = subnetPrefix ?? await scanner.detectLocalSubnetPrefix();
      final discovered = await scanner.scanSubnet(
        prefix,
        onProgress: (scanned, total) {
          _scanScanned = scanned;
          _scanTotal = total;
          _safeNotify();
        },
      );

      final result = _mergeDiscoveredDevices(discovered, addUnmatched: true);
      if (result.added > 0 || result.updated > 0) {
        await storage.saveSockets(_sockets);
      }

      return (
        totalFound: discovered.length,
        added: result.added,
        updated: result.updated,
      );
    } finally {
      _isScanning = false;
      _safeNotify();
    }
  }

  Future<String?> addManualSocket({
    required String name,
    required String ip,
    int port = CozyLifeProtocol.defaultPort,
  }) async {
    final cleanIp = ip.trim();
    final cleanName = name.trim();
    if (_sockets.any((s) => s.ip == cleanIp && s.port == port)) {
      return 'Alamat $cleanIp:$port sudah ada di daftar.';
    }

    final id = 'manual_${cleanIp}_$port';
    final socket = SmartSocket(
      id: id,
      name: cleanName.isNotEmpty ? cleanName : 'Socket $cleanIp',
      ip: cleanIp,
      port: port,
    );

    _sockets.add(socket);
    await storage.saveSockets(_sockets);
    _safeNotify();

    await refreshSocket(id);
    return null;
  }

  Future<String?> updateSocket({
    required String id,
    required String name,
    required String ip,
    int port = CozyLifeProtocol.defaultPort,
  }) async {
    final index = _indexOfId(id);
    if (index < 0) return 'Socket tidak ditemukan.';

    final cleanIp = ip.trim();
    final cleanName = name.trim();
    final duplicate = _sockets.any(
      (s) => s.id != id && s.ip == cleanIp && s.port == port,
    );
    if (duplicate) {
      return 'Alamat $cleanIp:$port sudah digunakan socket lain.';
    }

    final current = _sockets[index];
    final ipChanged = current.ip != cleanIp || current.port != port;
    _sockets[index] = current.copyWith(
      name: cleanName.isNotEmpty ? cleanName : current.name,
      ip: cleanIp,
      port: port,
      isOnline: ipChanged ? false : current.isOnline,
      lastError: ipChanged ? null : current.lastError,
    );

    await storage.saveSockets(_sockets);
    _safeNotify();

    if (ipChanged) {
      await refreshSocket(id);
    }
    return null;
  }

  Future<void> removeSocket(String id) async {
    _sockets.removeWhere((s) => s.id == id);
    await storage.saveSockets(_sockets);
    _safeNotify();
  }

  Future<void> resetToDefaults() async {
    _starterConfig = await _storageLoadStarter();
    final seeded = _starterConfig.sockets.where((s) => s.enabled).toList();
    _sockets
      ..clear()
      ..addAll(seeded);
    await storage.saveSockets(_sockets);
    _safeNotify();
    await refreshAll();
  }

  String exportStarterJson() {
    return storage.exportStarterJson(_sockets, baseConfig: _starterConfig);
  }

  Future<String?> importStarterJson(String rawJson) async {
    try {
      final parsed = SmartSocketStarterConfig.parseSocketsInput(rawJson);
      _sockets
        ..clear()
        ..addAll(parsed.where((s) => s.enabled));
      await storage.saveSockets(_sockets);
      _safeNotify();
      await refreshAll();
      return null;
    } on FormatException catch (e) {
      return e.message;
    } catch (e) {
      return 'JSON tidak valid: $e';
    }
  }

  bool _matchesIdentity(SmartSocket socket, CozyLifeDeviceInfo info) {
    final socketDid = socket.did?.trim();
    final infoDid = info.did.trim();
    if (socketDid != null &&
        socketDid.isNotEmpty &&
        infoDid.isNotEmpty &&
        socketDid != infoDid) {
      return false;
    }

    final socketMac = SmartSocket.normalizeMac(socket.mac);
    final infoMac = SmartSocket.normalizeMac(info.mac);
    if (socketMac != null && infoMac != null && socketMac != infoMac) {
      return false;
    }

    return true;
  }

  Future<void> _handleIdentityMismatch(
    SmartSocket current,
    CozyLifeDeviceInfo actualInfo,
  ) async {
    _replaceSocket(
      current.id,
      current.copyWith(
        isOnline: false,
        lastError: 'IP berubah (MAC tidak cocok), melacak IP baru...',
      ),
    );

    final ownerIdx = _findIdentityIndex(actualInfo);
    if (ownerIdx >= 0 && _sockets[ownerIdx].id != current.id) {
      final owner = _sockets[ownerIdx];
      _sockets[ownerIdx] = owner.copyWith(
        ip: current.ip,
        port: current.port,
        rssi: actualInfo.rssi ?? owner.rssi,
        firmwareVersion: actualInfo.sv ?? owner.firmwareVersion,
        isOnline: false,
        lastError: null,
      );
      await storage.saveSockets(_sockets);
      _safeNotify();
      await refreshSocket(owner.id, skipIfBusy: true);
    }
  }

  int _findIdentityIndex(CozyLifeDeviceInfo info) {
    final did = info.did.trim();
    final normMac = SmartSocket.normalizeMac(info.mac);

    return _sockets.indexWhere((s) {
      if (did.isNotEmpty && s.did == did) return true;
      if (normMac != null && SmartSocket.normalizeMac(s.mac) == normMac) {
        return true;
      }
      return false;
    });
  }

  /// Pencocokan dua tahap:
  /// 1) Cocokkan DID/MAC terlebih dahulu di seluruh daftar.
  /// 2) Hanya cocokkan IP jika socket belum punya DID maupun MAC (entri manual baru).
  int _findMatchingSocketIndex(CozyLifeDeviceInfo info, String ip) {
    final byIdentity = _findIdentityIndex(info);
    if (byIdentity >= 0) return byIdentity;

    return _sockets.indexWhere(
      (s) => s.ip == ip && s.did == null && s.mac == null,
    );
  }

  ({int added, int updated}) _mergeDiscoveredDevices(
    List<CozyLifeProbeResult> discovered, {
    required bool addUnmatched,
    Set<String>? relocateOnlyIds,
  }) {
    var added = 0;
    var updated = 0;

    for (final item in discovered) {
      final normMac = SmartSocket.normalizeMac(item.info.mac);
      final did = item.info.did.trim();
      final existingIdx = _findMatchingSocketIndex(item.info, item.ip);

      if (existingIdx >= 0) {
        final existing = _sockets[existingIdx];
        if (relocateOnlyIds != null &&
            !relocateOnlyIds.contains(existing.id)) {
          continue;
        }
        _sockets[existingIdx] = existing.copyWith(
          ip: item.ip,
          port: item.port,
          mac: normMac ?? existing.mac,
          did: did.isNotEmpty ? did : existing.did,
          pid: item.info.pid.isNotEmpty ? item.info.pid : existing.pid,
          dtp: item.info.dtp.isNotEmpty ? item.info.dtp : existing.dtp,
          firmwareVersion: item.info.sv ?? existing.firmwareVersion,
          rssi: item.info.rssi ?? existing.rssi,
          isOnline: true,
          dataSource: 'local',
          isOn: item.state?.isOn ?? existing.isOn,
          powerWatts: item.state?.powerWatts ?? existing.powerWatts,
          voltageVolts: item.state?.voltageVolts ?? existing.voltageVolts,
          currentMa: item.state?.currentMa ?? existing.currentMa,
          energyWh: item.state?.energyWh ?? existing.energyWh,
          totalEnergyRaw: item.state?.totalEnergyRaw ?? existing.totalEnergyRaw,
          lastUpdated: DateTime.now(),
          lastError: null,
        );
        updated++;
      } else if (addUnmatched) {
        final newId = did.isNotEmpty
            ? did
            : (normMac ?? '${item.ip}:${item.port}');
        final newIndex = _sockets.length + 1;
        _sockets.add(
          SmartSocket(
            id: newId,
            name: 'Socket $newIndex',
            ip: item.ip,
            port: item.port,
            mac: normMac,
            did: did.isNotEmpty ? did : null,
            pid: item.info.pid.isNotEmpty ? item.info.pid : null,
            dtp: item.info.dtp.isNotEmpty ? item.info.dtp : null,
            firmwareVersion: item.info.sv,
            rssi: item.info.rssi,
            isOnline: true,
            dataSource: 'local',
            isOn: item.state?.isOn ?? false,
            powerWatts: item.state?.powerWatts,
            voltageVolts: item.state?.voltageVolts,
            currentMa: item.state?.currentMa,
            energyWh: item.state?.energyWh,
            totalEnergyRaw: item.state?.totalEnergyRaw,
            lastUpdated: DateTime.now(),
          ),
        );
        added++;
      }
    }

    return (added: added, updated: updated);
  }

  Future<SmartSocketStarterConfig> _storageLoadStarter() {
    return storage.loadStarterConfig();
  }

  int _indexOfId(String id) => _sockets.indexWhere((s) => s.id == id);

  SmartSocket? _findById(String id) {
    final idx = _indexOfId(id);
    return idx >= 0 ? _sockets[idx] : null;
  }

  void _replaceSocket(String id, SmartSocket updated) {
    final idx = _indexOfId(id);
    if (idx >= 0) {
      _sockets[idx] = updated;
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _autoRefreshTimer?.cancel();
    super.dispose();
  }
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/smart_socket.dart';
import '../models/smart_socket_starter_config.dart';

/// Penyimpanan konfigurasi daftar smart socket menggunakan SharedPreferences
/// dengan inisialisasi awal dari asset `assets/smart_sockets_starter.json`.
class SocketStorageService {
  static const String storageKey = 'smart_sockets_v1';
  static const String starterAssetPath = 'assets/smart_sockets_starter.json';

  /// Daftar awal socket bawaan jika belum ada konfigurasi tersimpan.
  static List<SmartSocket> defaultSeedSockets() {
    return SmartSocketStarterConfig.fallback().sockets;
  }

  /// Memuat model JSON starter dari asset proyek (fallback aman jika asset tidak tersedia).
  Future<SmartSocketStarterConfig> loadStarterConfig({
    AssetBundle? bundle,
  }) async {
    try {
      final raw = await (bundle ?? rootBundle).loadString(starterAssetPath);
      final parsed = SmartSocketStarterConfig.fromJsonString(raw);
      if (parsed.sockets.isNotEmpty) {
        return parsed;
      }
    } catch (_) {
      // Fallback ke konfigurasi bawaan jika berjalan di lingkungan tanpa bundle asset.
    }
    return SmartSocketStarterConfig.fallback();
  }

  Future<List<SmartSocket>> loadSockets({AssetBundle? bundle}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);

    if (raw == null) {
      final starter = await loadStarterConfig(bundle: bundle);
      final seeded = starter.sockets.where((s) => s.enabled).toList();
      await saveSockets(seeded);
      return seeded;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return defaultSeedSockets();

      return decoded
          .whereType<Map>()
          .map(
            (e) => SmartSocket.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .where((s) => s.ip.isNotEmpty)
          .toList();
    } catch (_) {
      return defaultSeedSockets();
    }
  }

  Future<void> saveSockets(List<SmartSocket> sockets) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = sockets.map((s) => s.toJson()).toList();
    await prefs.setString(storageKey, jsonEncode(payload));
  }

  String exportStarterJson(
    List<SmartSocket> sockets, {
    SmartSocketStarterConfig? baseConfig,
  }) {
    final config = (baseConfig ?? SmartSocketStarterConfig.fallback())
        .copyWith(sockets: sockets);
    return config.toPrettyJson();
  }
}

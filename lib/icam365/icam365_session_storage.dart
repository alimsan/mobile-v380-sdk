import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'icam365_models.dart';

class Icam365SessionStorage {
  static const String storageKey = 'icam365_cloud_session_v1';

  Future<Icam365CloudSession?> loadSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final session = Icam365CloudSession.fromJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
      return session.isValid ? session : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(Icam365CloudSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(session.toJson()));
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storageKey);
  }
}

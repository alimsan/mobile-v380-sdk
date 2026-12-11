import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'icam365_crypto.dart';
import 'icam365_models.dart';

class Icam365CloudException implements Exception {
  final String message;
  final bool isAuthError;

  const Icam365CloudException(this.message, {this.isAuthError = false});

  @override
  String toString() => message;
}

class Icam365CloudClient {
  static const String defaultApiBaseUrl = 'https://api-ea01.tange365.com';
  static const String defaultOpenApiBaseUrl = 'https://openapi-ea01.tange365.com';

  final String apiBaseUrl;
  final String openApiBaseUrl;
  final Duration timeout;

  Icam365CloudClient({
    this.apiBaseUrl = defaultApiBaseUrl,
    this.openApiBaseUrl = defaultOpenApiBaseUrl,
    this.timeout = const Duration(seconds: 12),
  });

  static Map<String, dynamic> _basePayload() => <String, dynamic>{
        'X-Tg-App-Sdk-Version': '22231',
        'X-Tg-Sdk-Version': '22231',
        'app_version_no': '36705',
        'appid': '5920020',
        'appstore': 'google',
        'country_code': 'ID',
        'language': 'en-us',
        'pkgname': 'com.tange365.icam365',
        'platform': 'android',
        'version': '3.67.5',
        'version_no': '36705',
      };

  Future<Icam365CloudSession> login({
    required String email,
    required String password,
  }) async {
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty) {
      throw const Icam365CloudException('Email iCam365 tidak boleh kosong.');
    }
    if (password.isEmpty) {
      throw const Icam365CloudException('Password iCam365 tidak boleh kosong.');
    }

    final body = <String, dynamic>{
      ..._basePayload(),
      'area_code': '86',
      'pwd': password,
      'username': trimmedEmail,
    };

    final resp = await _postJson('$apiBaseUrl/app/user/login', body);
    final data = resp['data'];
    if (data is! Map) {
      throw const Icam365CloudException('Respons login Tange365 tidak valid.');
    }
    final token = (data['token'] as String? ?? '').trim();
    if (token.isEmpty) {
      throw const Icam365CloudException(
        'Token tidak ditemukan pada respons login.',
        isAuthError: true,
      );
    }

    return Icam365CloudSession(
      userId: (data['id'] as num?)?.toInt() ?? 0,
      email: (data['email'] as String?)?.trim().isNotEmpty == true
          ? (data['email'] as String).trim()
          : trimmedEmail,
      token: token,
      accountPassword: password,
      apiBaseUrl: apiBaseUrl,
      openApiBaseUrl: openApiBaseUrl,
      updatedAt: DateTime.now(),
    );
  }

  /// Menyegarkan password device & `tgwebrtc2` dari `/v2/device/connection`.
  /// Jika token kedaluwarsa (atau `forceRelogin`), otomatis login ulang memakai kredensial tersimpan.
  Future<({String password, String tgwebrtc2, Icam365CloudSession? session})?>
      refreshDeviceCredentials({
    required String deviceUuid,
    Icam365CloudSession? currentSession,
    String fallbackEmail = '',
    String fallbackPassword = '',
    bool forceRelogin = false,
  }) async {
    final cleanUuid = deviceUuid.trim();
    if (cleanUuid.isEmpty) return null;

    final existingToken = currentSession?.token.trim() ?? '';
    if (!forceRelogin && existingToken.isNotEmpty) {
      try {
        final fresh = await fetchDeviceConnection(
          token: existingToken,
          deviceUuid: cleanUuid,
        );
        if (fresh != null &&
            (fresh.password.isNotEmpty || fresh.tgwebrtc2.isNotEmpty)) {
          return (
            password: fresh.password,
            tgwebrtc2: fresh.tgwebrtc2,
            session: null,
          );
        }
      } catch (_) {}
    }

    final email = (currentSession?.email.trim().isNotEmpty == true)
        ? currentSession!.email.trim()
        : fallbackEmail.trim();
    final pwd = (currentSession?.accountPassword.isNotEmpty == true)
        ? currentSession!.accountPassword
        : fallbackPassword;
    if (email.isEmpty || pwd.isEmpty) return null;

    try {
      final newSession = await login(email: email, password: pwd);
      final fresh = await fetchDeviceConnection(
        token: newSession.token,
        deviceUuid: cleanUuid,
      );
      if (fresh == null) {
        return (password: '', tgwebrtc2: '', session: newSession);
      }
      return (
        password: fresh.password,
        tgwebrtc2: fresh.tgwebrtc2,
        session: newSession,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<Icam365CloudDevice>> fetchDevices({
    required String token,
  }) async {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const Icam365CloudException(
        'Token iCam365 kosong.',
        isAuthError: true,
      );
    }

    final body = <String, dynamic>{
      ..._basePayload(),
      'limit': '10000',
      'page': '1',
      'token': cleanToken,
    };

    final resp = await _postJson('$apiBaseUrl/app/v1/device/list', body);
    final data = resp['data'];
    if (data is! Map || data['list'] is! List) {
      return const [];
    }

    final list = data['list'] as List;
    return list
        .whereType<Map>()
        .map(
          (e) => Icam365CloudDevice.fromJson(
            e.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((d) => d.uuid.isNotEmpty)
        .toList(growable: false);
  }

  Future<({String password, String tgwebrtc2})?> fetchDeviceConnection({
    required String token,
    required String deviceUuid,
  }) async {
    final cleanToken = token.trim();
    final cleanUuid = deviceUuid.trim();
    if (cleanToken.isEmpty || cleanUuid.isEmpty) return null;

    final body = <String, dynamic>{
      ..._basePayload(),
      'device_id': cleanUuid,
      'token': cleanToken,
    };

    final headers = <String, String>{
      'X-Tg-App-Id': '5920020',
      'X-Tg-App-Pkgname': 'com.tange365.icam365',
      'X-Tg-App-Platform': 'android',
      'X-Tg-Platform': 'android',
      'X-Tg-App-Sdk-Version': '22231',
      'X-Tg-Sdk-Version': '22231',
      'x-tg-app-version': '3.67.5',
      'X-Tg-App-Store': 'google',
      'Accept-Language': 'en-us',
      'Authorization': cleanToken,
    };

    final resp = await _postJson(
      '$openApiBaseUrl/v2/device/connection',
      body,
      extraHeaders: headers,
    );
    final data = resp['data'];
    if (data is! Map) return null;
    final encoded = data[cleanUuid] as String?;
    if (encoded == null || encoded.trim().isEmpty) return null;

    final plainJson = Icam365Crypto.decodeObfuscatedBase64(encoded);
    final decoded = jsonDecode(plainJson);
    if (decoded is! Map) return null;

    return (
      password: decoded['pwd'] as String? ?? '',
      tgwebrtc2: decoded['tgwebrtc2'] as String? ?? '',
    );
  }

  Future<Uint8List?> downloadCoverImage(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) return null;
    final uri = Uri.tryParse(clean);
    if (uri == null || !uri.hasScheme) return null;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 6))) {
        builder.add(chunk);
        if (builder.length > 2 * 1024 * 1024) return null;
      }
      final bytes = builder.takeBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String url,
    Map<String, dynamic> body, {
    Map<String, String>? extraHeaders,
  }) async {
    final uri = Uri.parse(url);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers.set('Content-Type', 'application/json; charset=UTF-8');
      req.headers.set('User-Agent', 'okhttp/4.10.0');
      extraHeaders?.forEach(req.headers.set);

      final encodedBody = utf8.encode(jsonEncode(body));
      req.contentLength = encodedBody.length;
      req.add(encodedBody);

      final res = await req.close().timeout(timeout);
      final rawBody =
          await res.transform(utf8.decoder).join().timeout(timeout);

      Map<String, dynamic>? parsed;
      try {
        final d = jsonDecode(rawBody);
        if (d is Map) {
          parsed = d.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}

      if (res.statusCode >= 500) {
        throw Icam365CloudException(
          'Server Tange365 bermasalah (HTTP ${res.statusCode}).',
        );
      }
      if (parsed == null) {
        throw Icam365CloudException(
          'Respons server bukan JSON (HTTP ${res.statusCode}).',
        );
      }

      final code = (parsed['code'] as num?)?.toInt() ?? res.statusCode;
      final okFlag = (parsed['ok'] as num?)?.toInt() ?? 0;
      if (code != 200 && okFlag != 1) {
        final msg = (parsed['msg'] ?? parsed['message'] ?? 'Gagal autentikasi')
            .toString();
        final isAuth = res.statusCode == 401 ||
            res.statusCode == 403 ||
            code == 401 ||
            code == 403 ||
            code == 40001 ||
            code == 10004 ||
            msg.toLowerCase().contains('password') ||
            msg.toLowerCase().contains('token') ||
            msg.toLowerCase().contains('auth') ||
            msg.toLowerCase().contains('expired') ||
            msg.toLowerCase().contains('login');
        throw Icam365CloudException(
          'iCam365 ($code): $msg',
          isAuthError: isAuth,
        );
      }
      return parsed;
    } on Icam365CloudException {
      rethrow;
    } on SocketException catch (e) {
      throw Icam365CloudException('Gagal terhubung ke Tange365: ${e.message}');
    } catch (e) {
      throw Icam365CloudException('Kesalahan iCam365 Cloud: $e');
    } finally {
      client.close(force: true);
    }
  }
}

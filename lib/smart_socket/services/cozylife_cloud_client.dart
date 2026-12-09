import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/cloud_models.dart';

class CozyLifeCloudException implements Exception {
  const CozyLifeCloudException(
    this.message, {
    this.retCode,
    this.isAuthError = false,
  });

  final String message;
  final String? retCode;
  final bool isAuthError;

  @override
  String toString() => message;
}

/// Kontrak client CozyLife Cloud API agar mudah diuji dengan mock.
abstract class CozyLifeCloudClientBase {
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    String countryCode = '360',
    String imei = '5a6863c0cd61a22e',
  });

  Future<List<CloudDeviceSummary>> fetchDeviceList(String token);

  Future<DeviceEnergyStats> fetchDeviceStats({
    required String token,
    required String deviceId,
    int offsetHours = 8,
  });

  Future<List<DpidLogEntry>> fetchSwitchLogs({
    required String token,
    required String deviceId,
    int page = 1,
    int pageCount = 5,
  });
}

/// Client HTTP resmi CozyLife Cloud (`https://api-us.doiting.com`) berbasis `dart:io`.
class CozyLifeCloudHttpClient implements CozyLifeCloudClientBase {
  CozyLifeCloudHttpClient({
    this.baseUrl = 'https://api-us.doiting.com',
    this.timeout = const Duration(seconds: 10),
  });

  final String baseUrl;
  final Duration timeout;

  static const String _appVersion = '1.21.19';
  static const String _packageName = 'app.clpro.app';
  static const int _packageVersion = 572;
  static const int _systemVersion = 33;

  String get _cleanBaseUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  @override
  Future<CloudAuthSession> login({
    required String email,
    required String password,
    String countryCode = '360',
    String imei = '5a6863c0cd61a22e',
  }) async {
    final uri = Uri.parse('$_cleanBaseUrl/api/app/user/login');
    final body = <String, dynamic>{
      'mail': email.trim(),
      'country_number_code': countryCode,
      'imei': imei,
      'passwd': password,
      'lang': 'en',
      'platform': 'android',
      'lat': '0.0',
      'lng': '0.0',
      'package_name': _packageName,
      'user_term_version': '1.0.0',
      'user_privacy_version': '1.0.0',
      'package_version': _packageVersion,
      'systemVersion': _systemVersion,
    };

    final json = await _requestJson('POST', uri, body: body);
    final info = _requireMapInfo(json);
    final session = CloudAuthSession.fromJson(info);
    if (session.token.isEmpty) {
      throw const CozyLifeCloudException(
        'Login gagal: token tidak ditemukan pada respons.',
        isAuthError: true,
      );
    }
    return session;
  }

  @override
  Future<List<CloudDeviceSummary>> fetchDeviceList(String token) async {
    final uri = Uri.parse('$_cleanBaseUrl/api/v2/app/device_with_group/list')
        .replace(
      queryParameters: {
        'version': _appVersion,
        'platform': 'android',
        'token': token,
        'lang': 'en',
        'systemVersion': '$_systemVersion',
      },
    );

    final json = await _requestJson('GET', uri);
    final info = _requireMapInfo(json);
    final bind = info['device_bind'];
    if (bind is! Map) return const <CloudDeviceSummary>[];
    final list = bind['list'];
    if (list is! List) return const <CloudDeviceSummary>[];

    return list
        .whereType<Map>()
        .map(
          (item) => CloudDeviceSummary.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .where((d) => d.deviceId.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<DeviceEnergyStats> fetchDeviceStats({
    required String token,
    required String deviceId,
    int offsetHours = 8,
  }) async {
    final uri = Uri.parse('$_cleanBaseUrl/api/app/stat/device').replace(
      queryParameters: {
        'token': token,
        'device_id': deviceId,
        'feature': '1',
        'offset_hours': '$offsetHours',
      },
    );

    final json = await _requestJson('GET', uri);
    final info = _requireMapInfo(json);
    return DeviceEnergyStats.fromJson(info);
  }

  @override
  Future<List<DpidLogEntry>> fetchSwitchLogs({
    required String token,
    required String deviceId,
    int page = 1,
    int pageCount = 5,
  }) async {
    final encodedToken = Uri.encodeQueryComponent(token);
    final encodedDeviceId = Uri.encodeQueryComponent(deviceId);
    final uri = Uri.parse(
      '$_cleanBaseUrl/api/app/statistic/dpid_log'
      '?token=$encodedToken'
      '&device_id=$encodedDeviceId'
      '&dpids[]=1'
      '&page=$page'
      '&page_count=$pageCount',
    );

    final json = await _requestJson('GET', uri);
    final info = _requireMapInfo(json);
    final list = info['list'];
    if (list is! List) return const <DpidLogEntry>[];

    return list
        .whereType<Map>()
        .map(
          (item) => DpidLogEntry.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
  }) async {
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      final request = method == 'POST'
          ? await http.postUrl(uri).timeout(timeout)
          : await http.getUrl(uri).timeout(timeout);

      request.headers.set('Accept', 'application/json');
      request.headers.set('package', _packageName);
      request.headers.set('versionname', _appVersion);
      request.headers.set('lang', 'en');

      if (body != null) {
        request.headers.contentType =
            ContentType('application', 'json', charset: 'utf-8');
        request.add(utf8.encode(jsonEncode(body)));
      }

      final response = await request.close().timeout(timeout);
      final rawText =
          await response.transform(utf8.decoder).join().timeout(timeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CozyLifeCloudException(
          'HTTP ${response.statusCode} dari CozyLife Cloud.',
          isAuthError: response.statusCode == 401 || response.statusCode == 403,
        );
      }

      final decoded = jsonDecode(rawText);
      if (decoded is! Map) {
        throw const CozyLifeCloudException(
          'Format respons Cloud tidak valid.',
        );
      }
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));
      final ret = map['ret']?.toString() ?? '';
      final desc = map['desc']?.toString() ?? 'Unknown error';

      if (ret != '1') {
        final lowerDesc = desc.toLowerCase();
        final authErr = lowerDesc.contains('token') ||
            lowerDesc.contains('login') ||
            lowerDesc.contains('auth') ||
            lowerDesc.contains('password') ||
            ret == '401' ||
            ret == '403' ||
            ret == '1002' ||
            ret == '1003';
        throw CozyLifeCloudException(
          'CozyLife Cloud error ($ret): $desc',
          retCode: ret,
          isAuthError: authErr,
        );
      }

      return map;
    } on SocketException catch (e) {
      throw CozyLifeCloudException(
        'Gagal terhubung ke CozyLife Cloud (${e.message}).',
      );
    } on TimeoutException {
      throw const CozyLifeCloudException(
        'Koneksi ke CozyLife Cloud timeout.',
      );
    } on FormatException {
      throw const CozyLifeCloudException(
        'Respons CozyLife Cloud bukan JSON yang valid.',
      );
    } finally {
      http.close(force: true);
    }
  }

  Map<String, dynamic> _requireMapInfo(Map<String, dynamic> root) {
    final info = root['info'];
    if (info is Map) {
      return info.map((k, v) => MapEntry(k.toString(), v));
    }
    return const <String, dynamic>{};
  }
}

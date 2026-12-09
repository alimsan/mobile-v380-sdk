import 'package:flutter/services.dart';

/// Konfigurasi kredensial dan endpoint CozyLife Cloud dari `.env` atau `--dart-define`.
class CozyLifeEnvConfig {
  const CozyLifeEnvConfig({
    this.apiBaseUrl = 'https://api-us.doiting.com',
    this.email = '',
    this.password = '',
    this.token = '',
    this.countryCode = '360',
    this.imei = '5a6863c0cd61a22e',
    this.offsetHours = 8,
  });

  static const CozyLifeEnvConfig empty = CozyLifeEnvConfig();

  final String apiBaseUrl;
  final String email;
  final String password;
  final String token;
  final String countryCode;
  final String imei;
  final int offsetHours;

  bool get hasCredentials =>
      email.trim().isNotEmpty && password.trim().isNotEmpty;
  bool get hasToken => token.trim().isNotEmpty;
  bool get isConfigured => hasToken || hasCredentials;
}

/// Loader pure-Dart untuk file `.env` yang dibundel di Flutter assets.
class CozyLifeEnvConfigService {
  static const String defaultAssetPath = '.env';

  static Map<String, String> parseDotEnv(String raw) {
    final result = <String, String>{};
    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('export ')) {
        line = line.substring(7).trim();
      }
      final eqIndex = line.indexOf('=');
      if (eqIndex <= 0) continue;

      final key = line.substring(0, eqIndex).trim();
      var value = line.substring(eqIndex + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      result[key] = value;
    }
    return result;
  }

  Future<CozyLifeEnvConfig> load({
    AssetBundle? bundle,
    String assetPath = defaultAssetPath,
  }) async {
    var envMap = const <String, String>{};
    try {
      final raw = await (bundle ?? rootBundle).loadString(assetPath);
      envMap = parseDotEnv(raw);
    } catch (_) {
      envMap = const <String, String>{};
    }

    String pick(String key, String fallback, String defineVal) {
      if (defineVal.trim().isNotEmpty) return defineVal.trim();
      final fromFile = envMap[key]?.trim();
      if (fromFile != null && fromFile.isNotEmpty) return fromFile;
      return fallback;
    }

    final baseUrl = pick(
      'COZYLIFE_API_BASE_URL',
      'https://api-us.doiting.com',
      const String.fromEnvironment('COZYLIFE_API_BASE_URL'),
    );
    final email = pick(
      'COZYLIFE_EMAIL',
      '',
      const String.fromEnvironment('COZYLIFE_EMAIL'),
    );
    final password = pick(
      'COZYLIFE_PASSWORD',
      '',
      const String.fromEnvironment('COZYLIFE_PASSWORD'),
    );
    final token = pick(
      'COZYLIFE_TOKEN',
      '',
      const String.fromEnvironment('COZYLIFE_TOKEN'),
    );
    final countryCode = pick(
      'COZYLIFE_COUNTRY_CODE',
      '360',
      const String.fromEnvironment('COZYLIFE_COUNTRY_CODE'),
    );
    final imei = pick(
      'COZYLIFE_IMEI',
      '5a6863c0cd61a22e',
      const String.fromEnvironment('COZYLIFE_IMEI'),
    );
    final offsetRaw = pick(
      'COZYLIFE_OFFSET_HOURS',
      '8',
      const String.fromEnvironment('COZYLIFE_OFFSET_HOURS'),
    );

    return CozyLifeEnvConfig(
      apiBaseUrl: baseUrl,
      email: email,
      password: password,
      token: token,
      countryCode: countryCode,
      imei: imei,
      offsetHours: int.tryParse(offsetRaw) ?? 8,
    );
  }
}

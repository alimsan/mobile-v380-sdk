import 'dart:convert';
import 'dart:io';
import 'package:pointycastle/digests/sha1.dart';

class V380CloudDispatch {
  static const List<String> dispatchUrls = [
    'http://dispatch.av380.net:8001/api/v1/get_stream_server',
    'http://dispa1.av380.net:8001/api/v1/get_stream_server',
  ];

  static const String _signSalt = 'hsdata2022';

  static String computeSign({
    required int deviceId,
    required int platform,
    required int timestamp,
  }) {
    final raw = utf8.encode(
      'dev_id=$deviceId&platform=$platform&timestamp=$timestamp$_signSalt',
    );
    final digest = SHA1Digest().process(raw);
    final sb = StringBuffer();
    for (final b in digest) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static List<String> parseRelayIps(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody);
      if (decoded is! Map<String, dynamic>) return const [];
      if (decoded['code'] != 2000) return const [];
      final data = decoded['data'];
      if (data is! List) return const [];

      final ips = <String>[];
      final seen = <String>{};
      for (final item in data) {
        if (item is Map<String, dynamic>) {
          final ip = (item['ip'] as String? ?? '').trim();
          if (ip.isNotEmpty && seen.add(ip)) {
            ips.add(ip);
          }
        }
      }
      return ips;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> fetchRelayIps(
    int deviceId, {
    int platform = 10001,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (deviceId <= 0) return const [];

    for (final endpoint in dispatchUrls) {
      final client = HttpClient()..connectionTimeout = timeout;
      try {
        final ts = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
        final payload = jsonEncode({
          'dev_id': deviceId,
          'platform': platform,
          'timestamp': ts,
          'sign': computeSign(
            deviceId: deviceId,
            platform: platform,
            timestamp: ts,
          ),
        });

        final req = await client.postUrl(Uri.parse(endpoint)).timeout(timeout);
        req.headers.contentType = ContentType.json;
        req.write(payload);

        final resp = await req.close().timeout(timeout);
        final body = await utf8.decodeStream(resp).timeout(timeout);
        if (resp.statusCode == 200) {
          final ips = parseRelayIps(body);
          if (ips.isNotEmpty) return ips;
        }
      } catch (_) {
        // Try next dispatch endpoint.
      } finally {
        client.close(force: true);
      }
    }

    return const [];
  }
}

import 'dart:typed_data';
import 'icam365_crypto.dart';

class Icam365SignalingEndpoint {
  final String host;
  final int port;

  const Icam365SignalingEndpoint({
    required this.host,
    this.port = 9000,
  });

  @override
  String toString() => '$host:$port';
}

class Icam365ParsedSignalConfig {
  final String appKey;
  final List<Icam365SignalingEndpoint> servers;

  const Icam365ParsedSignalConfig({
    required this.appKey,
    required this.servers,
  });

  bool get isValid => appKey.isNotEmpty && servers.isNotEmpty;

  /// Mendekode nilai `tgwebrtc2` (baik base64 XOR obfuscated maupun plaintext `appKey@host:port,...`).
  static Icam365ParsedSignalConfig? parse(String rawConfig) {
    final trimmed = rawConfig.trim();
    if (trimmed.isEmpty) return null;

    String decoded = trimmed;
    if (!trimmed.contains('@')) {
      try {
        decoded = Icam365Crypto.decodeObfuscatedBase64(trimmed);
      } catch (_) {
        return null;
      }
    }

    final atIdx = decoded.indexOf('@');
    if (atIdx <= 0 || atIdx >= decoded.length - 1) return null;

    final appKey = decoded.substring(0, atIdx).trim();
    final hostPart = decoded.substring(atIdx + 1).trim();
    final endpoints = <Icam365SignalingEndpoint>[];

    for (final entry in hostPart.split(',')) {
      final item = entry.trim();
      if (item.isEmpty) continue;
      final colonIdx = item.lastIndexOf(':');
      if (colonIdx <= 0) {
        endpoints.add(Icam365SignalingEndpoint(host: item, port: 9000));
        continue;
      }
      final host = item.substring(0, colonIdx).trim();
      final port = int.tryParse(item.substring(colonIdx + 1).trim()) ?? 9000;
      if (host.isNotEmpty) {
        endpoints.add(Icam365SignalingEndpoint(host: host, port: port));
      }
    }

    if (appKey.isEmpty || endpoints.isEmpty) return null;
    return Icam365ParsedSignalConfig(appKey: appKey, servers: endpoints);
  }
}

class Icam365CloudSession {
  final int userId;
  final String email;
  final String token;
  final String accountPassword;
  final String apiBaseUrl;
  final String openApiBaseUrl;
  final DateTime? updatedAt;

  const Icam365CloudSession({
    this.userId = 0,
    required this.email,
    required this.token,
    this.accountPassword = '',
    this.apiBaseUrl = 'https://api-ea01.tange365.com',
    this.openApiBaseUrl = 'https://openapi-ea01.tange365.com',
    this.updatedAt,
  });

  bool get isValid => token.trim().isNotEmpty;

  Icam365CloudSession copyWith({
    int? userId,
    String? email,
    String? token,
    String? accountPassword,
    String? apiBaseUrl,
    String? openApiBaseUrl,
    DateTime? updatedAt,
  }) {
    return Icam365CloudSession(
      userId: userId ?? this.userId,
      email: email ?? this.email,
      token: token ?? this.token,
      accountPassword: accountPassword ?? this.accountPassword,
      apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
      openApiBaseUrl: openApiBaseUrl ?? this.openApiBaseUrl,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'userId': userId,
      'email': email,
      'token': token,
      if (accountPassword.isNotEmpty) 'accountPassword': accountPassword,
      'apiBaseUrl': apiBaseUrl,
      'openApiBaseUrl': openApiBaseUrl,
      if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
    };
  }

  factory Icam365CloudSession.fromJson(Map<String, dynamic> json) {
    final rawTs = json['updatedAt'] as String?;
    return Icam365CloudSession(
      userId: (json['userId'] as num?)?.toInt() ?? 0,
      email: (json['email'] as String? ?? '').trim(),
      token: (json['token'] as String? ?? '').trim(),
      accountPassword: json['accountPassword'] as String? ?? '',
      apiBaseUrl: (json['apiBaseUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['apiBaseUrl'] as String).trim()
          : 'https://api-ea01.tange365.com',
      openApiBaseUrl:
          (json['openApiBaseUrl'] as String?)?.trim().isNotEmpty == true
              ? (json['openApiBaseUrl'] as String).trim()
              : 'https://openapi-ea01.tange365.com',
      updatedAt: rawTs != null ? DateTime.tryParse(rawTs) : null,
    );
  }
}

class Icam365CloudDevice {
  final int id;
  final String uuid;
  final String name;
  final String password;
  final String desKey;
  final String tgwebrtc2;
  final String imagePath;
  final String firmwareVersion;
  final bool isOnline;

  const Icam365CloudDevice({
    required this.id,
    required this.uuid,
    required this.name,
    required this.password,
    this.desKey = '',
    required this.tgwebrtc2,
    this.imagePath = '',
    this.firmwareVersion = '',
    this.isOnline = true,
  });

  factory Icam365CloudDevice.fromJson(Map<String, dynamic> json) {
    final rawOnline = json['is_online'];
    final online = rawOnline == 1 ||
        rawOnline == true ||
        rawOnline?.toString() == '1';
    return Icam365CloudDevice(
      id: (json['id'] as num?)?.toInt() ?? 0,
      uuid: (json['uuid'] as String? ?? '').trim(),
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'iCam365 Camera',
      password: json['password'] as String? ?? '',
      desKey: json['des_key'] as String? ?? '',
      tgwebrtc2: (json['tgwebrtc2'] as String? ?? '').trim(),
      imagePath: (json['image_path'] as String? ?? '').trim(),
      firmwareVersion: (json['current_version_code'] as String? ?? '').trim(),
      isOnline: online,
    );
  }
}

class TangeTurnServer {
  final String host;
  final int port;
  final int protocol; // 0 = UDP, 1 = TCP
  final String username;
  final String password;

  const TangeTurnServer({
    required this.host,
    required this.port,
    required this.protocol,
    required this.username,
    required this.password,
  });

  bool get isTcp => protocol == 1;
}

class TangeIceCandidate {
  final String type; // host, srflx, relay, prflx
  final String ip;
  final int port;

  const TangeIceCandidate({
    required this.type,
    required this.ip,
    required this.port,
  });

  @override
  String toString() => '$type:$ip:$port';
}

class TangeSignalResult {
  final String clientId;
  final String sessionId;
  final String localUfrag;
  final String localPwd;
  final String remoteUfrag;
  final String remotePwd;
  final Uint8List key16;
  final List<TangeTurnServer> turnServers;
  final List<TangeIceCandidate> remoteCandidates;

  const TangeSignalResult({
    required this.clientId,
    required this.sessionId,
    required this.localUfrag,
    required this.localPwd,
    required this.remoteUfrag,
    required this.remotePwd,
    required this.key16,
    required this.turnServers,
    required this.remoteCandidates,
  });
}

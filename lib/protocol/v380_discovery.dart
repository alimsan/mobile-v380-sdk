import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../models/discovered_device.dart';

class V380Discovery {
  static const int _discoveryPort = 10008;
  static const int _listenPort = 10009;
  static final List<int> _searchPayload = ascii.encode('NVDEVSEARCH^100');

  static Future<List<DiscoveredDevice>> discover({
    Duration timeout = const Duration(seconds: 2),
    List<String> extraUnicastIps = const [],
  }) async {
    RawDatagramSocket? socket;
    try {
      try {
        socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          _listenPort,
          reuseAddress: true,
        );
      } catch (_) {
        socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          0,
          reuseAddress: true,
        );
      }
      socket.broadcastEnabled = true;

      final targets = <InternetAddress>{
        InternetAddress('255.255.255.255'),
      };

      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: false,
        );
        for (final iface in interfaces) {
          for (final addr in iface.addresses) {
            final parts = addr.address.split('.');
            if (parts.length == 4) {
              targets.add(
                InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'),
              );
            }
          }
        }
      } catch (_) {}

      for (final ip in extraUnicastIps) {
        final parsed = InternetAddress.tryParse(ip.trim());
        if (parsed != null) {
          targets.add(parsed);
        }
      }

      final found = <String, DiscoveredDevice>{};
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        while (true) {
          final datagram = socket?.receive();
          if (datagram == null) break;
          final raw = utf8.decode(datagram.data, allowMalformed: true);
          final parsed = parseResponse(raw, datagram.address.address);
          if (parsed != null) {
            final key = parsed.mac.isNotEmpty
                ? parsed.mac.toLowerCase()
                : parsed.deviceId.toString();
            found[key] = parsed;
          }
        }
      });

      final retryDelay = Duration(
        milliseconds: (timeout.inMilliseconds / 3).round().clamp(150, 500),
      );
      for (int attempt = 0; attempt < 3; attempt++) {
        for (final target in targets) {
          try {
            socket.send(_searchPayload, target, _discoveryPort);
          } catch (_) {}
        }
        await Future<void>.delayed(retryDelay);
      }

      await sub.cancel();
      return found.values.toList();
    } finally {
      socket?.close();
    }
  }

  static DiscoveredDevice? parseResponse(String data, String sourceIp) {
    final parts = data.split('^');
    if (parts.length < 13 || parts[0] != 'NVDEVRESULT') {
      return null;
    }

    final mac = parts[2].trim();
    final ip = parts[3].trim().isNotEmpty ? parts[3].trim() : sourceIp;
    final port = int.tryParse(parts[9].trim()) ?? 8800;
    final deviceId = int.tryParse(parts[12].trim()) ?? 0;
    if (deviceId == 0 && mac.isEmpty) return null;

    return DiscoveredDevice(
      ip: ip,
      mac: mac,
      deviceId: deviceId,
      port: port,
    );
  }
}

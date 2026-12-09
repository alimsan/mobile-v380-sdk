import 'dart:io';

import '../models/smart_socket.dart';
import 'cozylife_client.dart';
import 'cozylife_protocol.dart';

/// Layanan untuk mendeteksi subnet Wi-Fi lokal dan memindai perangkat CozyLife di port 5555.
class LanScannerService {
  LanScannerService({required this.client});

  final CozyLifeClientBase client;

  /// Mendeteksi prefix subnet IPv4 lokal (misal `192.168.1`), fallback ke `192.168.1`.
  Future<String> detectLocalSubnetPrefix() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      final candidates = <String>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (_isPrivateIpv4(ip)) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              candidates.add('${parts[0]}.${parts[1]}.${parts[2]}');
            }
          }
        }
      }

      final preferred = candidates.where((p) => p.startsWith('192.168.')).toList();
      if (preferred.isNotEmpty) return preferred.first;
      if (candidates.isNotEmpty) return candidates.first;
    } catch (_) {
      // Fallback ke default subnet router F660.
    }
    return '192.168.1';
  }

  /// Memindai host `.1` sampai `.254` secara batch paralel.
  /// Jika [targetMacs] atau [targetDids] diisi, pemindaian berhenti lebih awal
  /// segera setelah seluruh perangkat target ditemukan.
  Future<List<CozyLifeProbeResult>> scanSubnet(
    String subnetPrefix, {
    int port = CozyLifeProtocol.defaultPort,
    int batchSize = 48,
    Duration probeTimeout = const Duration(milliseconds: 400),
    Set<String> skipIps = const {},
    Set<String> targetMacs = const {},
    Set<String> targetDids = const {},
    void Function(int scanned, int total)? onProgress,
  }) async {
    final cleanPrefix = _normalizePrefix(subnetPrefix);
    const total = 254;
    final found = <CozyLifeProbeResult>[];
    final remainingMacs = targetMacs
        .map(SmartSocket.normalizeMac)
        .whereType<String>()
        .toSet();
    final remainingDids = targetDids
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    final hasTargets = remainingMacs.isNotEmpty || remainingDids.isNotEmpty;

    for (var start = 1; start <= total; start += batchSize) {
      final end = (start + batchSize - 1) > total ? total : (start + batchSize - 1);
      final futures = <Future<CozyLifeProbeResult?>>[];

      for (var host = start; host <= end; host++) {
        final ip = '$cleanPrefix.$host';
        if (skipIps.contains(ip)) continue;
        futures.add(client.probeDevice(ip, port: port, timeout: probeTimeout));
      }

      if (futures.isNotEmpty) {
        final results = await Future.wait(futures);
        for (final item in results) {
          if (item == null) continue;
          found.add(item);

          if (hasTargets) {
            final normMac = SmartSocket.normalizeMac(item.info.mac);
            final did = item.info.did.trim();
            if (normMac != null) remainingMacs.remove(normMac);
            if (did.isNotEmpty) remainingDids.remove(did);
          }
        }
      }

      if (hasTargets && remainingMacs.isEmpty && remainingDids.isEmpty) {
        onProgress?.call(total, total);
        return found;
      }

      onProgress?.call(end, total);
    }

    return found;
  }

  static String _normalizePrefix(String input) {
    final trimmed = input.trim();
    final parts = trimmed.split('.').where((e) => e.isNotEmpty).toList();
    if (parts.length >= 3) {
      return '${parts[0]}.${parts[1]}.${parts[2]}';
    }
    return '192.168.1';
  }

  static bool _isPrivateIpv4(String ip) {
    final parts = ip.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((e) => e == null)) return false;
    final a = parts[0]!;
    final b = parts[1]!;
    if (a == 192 && b == 168) return true;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }
}

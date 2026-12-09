import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/cloud_models.dart';
import '../models/smart_socket.dart';
import '../services/cozylife_protocol.dart';

class SocketFormResult {
  const SocketFormResult({
    required this.name,
    required this.ip,
    required this.port,
  });

  final String name;
  final String ip;
  final int port;
}

/// Dialog tambah atau edit nama & IP smart socket.
Future<SocketFormResult?> showSocketFormDialog(
  BuildContext context, {
  SmartSocket? initial,
}) {
  final formKey = GlobalKey<FormState>();
  final nameController = TextEditingController(text: initial?.name ?? '');
  final ipController = TextEditingController(text: initial?.ip ?? '192.168.1.');
  final portController = TextEditingController(
    text: (initial?.port ?? CozyLifeProtocol.defaultPort).toString(),
  );

  return showDialog<SocketFormResult>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(initial == null ? 'Tambah Smart Socket' : 'Ubah Smart Socket'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nama Socket',
                  hintText: 'Misal: Ruang Tamu / AC Kamar',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Nama socket tidak boleh kosong';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: ipController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Alamat IP Lokal',
                  hintText: '192.168.1.3',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (!_isValidIpv4(text)) {
                    return 'Masukkan alamat IPv4 yang valid';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: portController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Port TCP',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final parsed = int.tryParse(value?.trim() ?? '');
                  if (parsed == null || parsed <= 0 || parsed > 65535) {
                    return 'Port harus antara 1 - 65535';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(
                SocketFormResult(
                  name: nameController.text.trim(),
                  ip: ipController.text.trim(),
                  port: int.parse(portController.text.trim()),
                ),
              );
            },
            child: const Text('Simpan'),
          ),
        ],
      );
    },
  );
}

/// Dialog konfirmasi prefix subnet sebelum memindai LAN port 5555.
Future<String?> showScanLanDialog(
  BuildContext context, {
  required String initialPrefix,
}) {
  final controller = TextEditingController(text: initialPrefix);
  final formKey = GlobalKey<FormState>();

  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Scan Jaringan Wi-Fi'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Aplikasi akan memindai alamat .1 sampai .254 pada port TCP 5555 untuk menemukan socket CozyLife.',
                style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Prefix Subnet',
                  hintText: '192.168.1',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final parts = (value ?? '').trim().split('.');
                  if (parts.length != 3 ||
                      parts.any((p) {
                        final n = int.tryParse(p);
                        return n == null || n < 0 || n > 255;
                      })) {
                    return 'Format subnet harus 3 oktet (misal 192.168.1)';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton.icon(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(controller.text.trim());
            },
            icon: const Icon(Icons.radar),
            label: const Text('Mulai Scan'),
          ),
        ],
      );
    },
  );
}

Future<bool> showConfirmMasterActionDialog(
  BuildContext context, {
  required bool turnOn,
  required int count,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(turnOn ? 'Nyalakan Semua Socket?' : 'Matikan Semua Socket?'),
        content: Text(
          turnOn
              ? 'Semua $count socket terdaftar akan dinyalakan sekaligus.'
              : 'Semua $count socket terdaftar akan dimatikan sekaligus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor:
                  turnOn ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(turnOn ? 'Nyalakan' : 'Matikan'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

Future<bool> showConfirmDeleteDialog(
  BuildContext context, {
  required SmartSocket socket,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Hapus Socket?'),
        content: Text('Hapus "${socket.name}" (${socket.ip}) dari daftar?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Dialog menampilkan JSON starter saat ini dengan tombol salin ke clipboard.
Future<void> showExportStarterJsonDialog(
  BuildContext context, {
  required String jsonText,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Starter JSON Konfigurasi'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: SelectableText(
                jsonText,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: Color(0xFFCBD5E1),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Tutup'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: jsonText));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Salin JSON'),
          ),
        ],
      );
    },
  );
}

/// Dialog untuk menempel/mengimpor JSON starter konfigurasi smart socket.
Future<String?> showImportStarterJsonDialog(BuildContext context) {
  final controller = TextEditingController();
  final formKey = GlobalKey<FormState>();

  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Import Starter JSON'),
        content: SizedBox(
          width: 480,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tempel JSON format {"sockets": [...]} atau array [...] untuk mengganti daftar socket.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: controller,
                  maxLines: 10,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: '{"sockets": [{"name": "Socket 1", "ip": "192.168.1.3"}]}',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'JSON tidak boleh kosong';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final data = await Clipboard.getData('text/plain');
              if (data?.text != null) {
                controller.text = data!.text!;
              }
            },
            icon: const Icon(Icons.paste, size: 18),
            label: const Text('Tempel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(dialogContext).pop(controller.text.trim());
            },
            child: const Text('Import'),
          ),
        ],
      );
    },
  );
}

/// Dialog konfirmasi reset daftar socket kembali ke isi `assets/smart_sockets_starter.json`.
Future<bool> showConfirmResetStarterDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text('Reset ke Starter JSON?'),
        content: const Text(
          'Daftar socket saat ini akan dikembalikan ke konfigurasi bawaan di smart_sockets_starter.json.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

class CloudAuthDialogResult {
  const CloudAuthDialogResult.login({
    required this.email,
    required this.password,
  })  : token = null,
        isLogout = false;

  const CloudAuthDialogResult.token(this.token)
      : email = null,
        password = null,
        isLogout = false;

  const CloudAuthDialogResult.logout()
      : email = null,
        password = null,
        token = null,
        isLogout = true;

  final String? email;
  final String? password;
  final String? token;
  final bool isLogout;
}

/// Dialog login CozyLife Cloud (Email+Password atau Token manual) dengan info status `.env`.
Future<CloudAuthDialogResult?> showCloudAuthDialog(
  BuildContext context, {
  required bool isAuthenticated,
  required bool hasEnvConfig,
  String? currentEmail,
  String? cloudError,
}) {
  final formKey = GlobalKey<FormState>();
  final emailController = TextEditingController(text: currentEmail ?? '');
  final passwordController = TextEditingController();
  final tokenController = TextEditingController();
  var useTokenMode = false;
  var obscurePassword = true;

  return showDialog<CloudAuthDialogResult>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF1E293B),
            title: const Row(
              children: [
                Icon(Icons.cloud_outlined, color: Color(0xFF38BDF8)),
                SizedBox(width: 10),
                Text('CozyLife Cloud'),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isAuthenticated
                                ? 'Status: Terhubung ke CozyLife Cloud'
                                : 'Status: Belum login Cloud',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isAuthenticated
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFFF59E0B),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hasEnvConfig
                                ? '.env terkonfigurasi untuk auto-login.'
                                : 'Tip: Anda juga bisa isi COZYLIFE_EMAIL & COZYLIFE_PASSWORD di file .env.',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          if (cloudError != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              cloudError,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFFCA5A5),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Email & Password'),
                          selected: !useTokenMode,
                          onSelected: (_) =>
                              setState(() => useTokenMode = false),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Token Manual'),
                          selected: useTokenMode,
                          onSelected: (_) =>
                              setState(() => useTokenMode = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!useTokenMode) ...[
                      TextFormField(
                        controller: emailController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Email CozyLife',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) {
                          if (v == null || !v.contains('@')) {
                            return 'Masukkan email yang valid';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: passwordController,
                        obscureText: obscurePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () => setState(
                              () => obscurePassword = !obscurePassword,
                            ),
                          ),
                        ),
                        validator: (v) {
                          if (v == null || v.isEmpty) {
                            return 'Password tidak boleh kosong';
                          }
                          return null;
                        },
                      ),
                    ] else ...[
                      TextFormField(
                        controller: tokenController,
                        decoration: const InputDecoration(
                          labelText: 'Token Cloud (us_...)',
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Token tidak boleh kosong';
                          }
                          return null;
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              if (isAuthenticated)
                TextButton(
                  onPressed: () => Navigator.of(dialogContext)
                      .pop(const CloudAuthDialogResult.logout()),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFFCA5A5),
                  ),
                  child: const Text('Logout'),
                ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  if (useTokenMode) {
                    Navigator.of(dialogContext).pop(
                      CloudAuthDialogResult.token(tokenController.text.trim()),
                    );
                  } else {
                    Navigator.of(dialogContext).pop(
                      CloudAuthDialogResult.login(
                        email: emailController.text.trim(),
                        password: passwordController.text,
                      ),
                    );
                  }
                },
                child: Text(useTokenMode ? 'Simpan Token' : 'Login'),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Sheet menampilkan statistik penggunaan energi (kWh) dari `/api/app/stat/device`
/// dan riwayat switch terbaru dari `/api/app/statistic/dpid_log`.
Future<void> showEnergyStatsSheet(
  BuildContext context, {
  required SmartSocket socket,
  required DeviceEnergyStats stats,
  required List<DpidLogEntry> logs,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1E293B),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      return DefaultTabController(
        length: 3,
        child: DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.5,
          maxChildSize: 0.92,
          expand: false,
          builder: (context, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: ListView(
                controller: scrollController,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFF475569),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Statistik Energi • ${socket.name}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'DID: ${socket.did ?? '-'} • Update Cloud',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _KwhCard(
                          label: 'Hari Ini',
                          kwh: stats.todayKwh,
                          accent: const Color(0xFF10B981),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _KwhCard(
                          label: 'Kemarin',
                          kwh: stats.yesterdayKwh,
                          accent: const Color(0xFF38BDF8),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _KwhCard(
                          label: 'Bulan Ini',
                          kwh: stats.monthKwh,
                          accent: const Color(0xFFF59E0B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const TabBar(
                    tabs: [
                      Tab(text: '7 Hari'),
                      Tab(text: '5 Minggu'),
                      Tab(text: '3 Bulan'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 220,
                    child: TabBarView(
                      children: [
                        _KwhBreakdownList(entries: stats.daily7DaysKwh),
                        _KwhBreakdownList(entries: stats.weekly5WeeksKwh),
                        _KwhBreakdownList(entries: stats.monthly3MonthsKwh),
                      ],
                    ),
                  ),
                  if (logs.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Riwayat Switch Terbaru',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final log in logs)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          log.isSwitchOn
                              ? Icons.power_settings_new
                              : Icons.power_off_outlined,
                          size: 18,
                          color: log.isSwitchOn
                              ? const Color(0xFF10B981)
                              : const Color(0xFF94A3B8),
                        ),
                        title: Text(
                          log.isSwitchOn ? 'Menyala (ON)' : 'Mati (OFF)',
                          style: const TextStyle(fontSize: 13),
                        ),
                        trailing: Text(
                          log.timestamp != null
                              ? _formatDateTime(log.timestamp!)
                              : 'SN ${log.sn}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

class _KwhCard extends StatelessWidget {
  const _KwhCard({
    required this.label,
    required this.kwh,
    required this.accent,
  });

  final String label;
  final double kwh;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 4),
          Text(
            '${kwh.toStringAsFixed(2)} kWh',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _KwhBreakdownList extends StatelessWidget {
  const _KwhBreakdownList({required this.entries});

  final Map<String, double> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada data statistik.',
          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
        ),
      );
    }

    final maxVal = entries.values.fold<double>(
      0.001,
      (m, v) => v > m ? v : m,
    );
    final items = entries.entries.toList();

    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final item = items[idx];
        final ratio = (item.value / maxVal).clamp(0.0, 1.0);
        return Row(
          children: [
            SizedBox(
              width: 86,
              child: Text(
                item.key,
                style: const TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
              ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 8,
                  backgroundColor: const Color(0xFF0F172A),
                  color: const Color(0xFF38BDF8),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 74,
              child: Text(
                '${item.value.toStringAsFixed(2)} kWh',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

String _formatDateTime(DateTime dt) {
  final y = dt.year.toString();
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

bool _isValidIpv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    final numVal = int.tryParse(part);
    if (numVal == null || numVal < 0 || numVal > 255) return false;
  }
  return true;
}

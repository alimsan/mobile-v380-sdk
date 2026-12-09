import 'package:flutter/material.dart';

import '../controllers/socket_controller.dart';
import '../models/smart_socket.dart';
import '../widgets/socket_card.dart';
import '../widgets/socket_dialogs.dart';

/// Halaman utama kontrol & monitoring seluruh CozyLife Smart Socket.
class SmartSocketScreen extends StatelessWidget {
  const SmartSocketScreen({super.key, required this.controller});

  final SocketController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final sockets = controller.sockets;

        return Scaffold(
          backgroundColor: const Color(0xFF0D1117),
          appBar: AppBar(
            backgroundColor: const Color(0xFF161B22),
            titleSpacing: 12,
            title: const Row(
              children: [
                Icon(Icons.power_outlined, color: Color(0xFF3FB950), size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Smart Socket',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: controller.autoRefreshEnabled
                    ? 'Auto-sync aktif (tiap 5 dtk)'
                    : 'Auto-sync nonaktif',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(
                  controller.autoRefreshEnabled
                      ? Icons.sync
                      : Icons.sync_disabled,
                  color: controller.autoRefreshEnabled
                      ? const Color(0xFF3FB950)
                      : const Color(0xFF8B949E),
                ),
                onPressed: () {
                  final next = !controller.autoRefreshEnabled;
                  controller.setAutoRefresh(next);
                  _showSnack(
                    context,
                    next ? 'Auto-sync diaktifkan' : 'Auto-sync dijeda',
                  );
                },
              ),
              IconButton(
                tooltip: 'Scan Wi-Fi (Port 5555)',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: const Icon(Icons.radar),
                onPressed: controller.isScanning
                    ? null
                    : () => _handleScanLan(context),
              ),
              IconButton(
                tooltip: 'Tambah Socket Manual',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: const Icon(Icons.add_circle_outline),
                onPressed: () => _handleAddSocket(context),
              ),
              IconButton(
                tooltip: controller.isCloudAuthenticated
                    ? 'CozyLife Cloud (Terhubung)'
                    : 'Login CozyLife Cloud (Selular)',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(
                  controller.isCloudAuthenticated
                      ? Icons.cloud_done
                      : Icons.cloud_outlined,
                  color: controller.isCloudAuthenticated
                      ? const Color(0xFF58A6FF)
                      : const Color(0xFF8B949E),
                ),
                onPressed: () => _handleCloudAuth(context),
              ),
              PopupMenuButton<String>(
                tooltip: 'Menu Smart Socket',
                icon: const Icon(Icons.more_vert),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                color: const Color(0xFF161B22),
                onSelected: (value) {
                  if (value == 'refresh' && !controller.isRefreshingAll) {
                    controller.refreshAll();
                  }
                  if (value == 'export') _handleExportJson(context);
                  if (value == 'import') _handleImportJson(context);
                  if (value == 'reset') _handleResetStarter(context);
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'refresh',
                    enabled: !controller.isRefreshingAll,
                    child: const Row(
                      children: [
                        Icon(Icons.refresh, size: 18),
                        SizedBox(width: 10),
                        Text('Refresh Semua'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'export',
                    child: Row(
                      children: [
                        Icon(Icons.code, size: 18),
                        SizedBox(width: 10),
                        Text('Export / Lihat Starter JSON'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: Row(
                      children: [
                        Icon(Icons.file_upload_outlined, size: 18),
                        SizedBox(width: 10),
                        Text('Import Starter JSON'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'reset',
                    child: Row(
                      children: [
                        Icon(Icons.restart_alt, size: 18),
                        SizedBox(width: 10),
                        Text('Reset ke Starter JSON'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () => controller.refreshAll(),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  sliver: SliverToBoxAdapter(
                    child: _SummaryBanner(
                      totalCount: sockets.length,
                      onlineCount: controller.onlineCount,
                      activeCount: controller.activeCount,
                      totalPowerWatts: controller.totalPowerWatts,
                      connectionMode: controller.connectionMode,
                      onModeChanged: controller.setConnectionMode,
                      isRefreshing: controller.isRefreshingAll ||
                          controller.isCloudSyncing,
                      onTurnAllOn: sockets.isEmpty
                          ? null
                          : () => _handleTurnAll(context, true),
                      onTurnAllOff: sockets.isEmpty
                          ? null
                          : () => _handleTurnAll(context, false),
                    ),
                  ),
                ),
                if (controller.cloudError != null &&
                    (controller.connectionMode ==
                            SocketConnectionMode.cloudOnly ||
                        !sockets.any((s) => s.isOnline)))
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: _CloudErrorBanner(
                        message: controller.cloudError!,
                        onLogin: () => _handleCloudAuth(context),
                        onRetry: () => controller.refreshFromCloud(),
                      ),
                    ),
                  ),
                if (controller.isScanning || controller.isRelocating)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: _ScanProgressBanner(
                        scanned: controller.scanScanned,
                        total: controller.scanTotal,
                        isRelocating: controller.isRelocating,
                      ),
                    ),
                  ),
                if (sockets.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptySocketsView(
                      onScan: () => _handleScanLan(context),
                      onAddManual: () => _handleAddSocket(context),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.crossAxisExtent >= 700;
                        if (isWide) {
                          return SliverGrid(
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              mainAxisExtent: 256,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (context, index) =>
                                  _buildCard(context, sockets[index]),
                              childCount: sockets.length,
                            ),
                          );
                        }

                        return SliverList.separated(
                          itemCount: sockets.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) =>
                              _buildCard(context, sockets[index]),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCard(BuildContext context, SmartSocket socket) {
    return SocketCard(
      key: ValueKey(socket.id),
      socket: socket,
      onToggle: () async {
        final error = await controller.toggleSocket(socket.id);
        if (error != null && context.mounted) {
          _showSnack(context, error, isError: true);
        }
      },
      onRefresh: () => controller.refreshSocket(socket.id),
      onEdit: () => _handleEditSocket(context, socket),
      onDelete: () => _handleDeleteSocket(context, socket),
      onRelocate: controller.isRelocating || controller.isScanning
          ? null
          : () => _handleRelocateOffline(context),
      onViewStats: () => _handleViewStats(context, socket),
    );
  }

  Future<void> _handleCloudAuth(BuildContext context) async {
    final result = await showCloudAuthDialog(
      context,
      isAuthenticated: controller.isCloudAuthenticated,
      hasEnvConfig: controller.envConfig.isConfigured,
      currentEmail: controller.cloudSession?.email ??
          (controller.envConfig.email.isEmpty
              ? null
              : controller.envConfig.email),
      cloudError: controller.cloudError,
    );
    if (result == null || !context.mounted) return;

    if (result.isLogout) {
      await controller.logoutCloud();
      if (context.mounted) {
        _showSnack(context, 'Logout dari CozyLife Cloud.');
      }
      return;
    }

    String? error;
    if (result.token != null) {
      error = await controller.setCloudToken(result.token!);
    } else if (result.email != null && result.password != null) {
      error = await controller.loginCloud(
        email: result.email!,
        password: result.password!,
      );
    }

    if (!context.mounted) return;
    if (error != null) {
      _showSnack(context, error, isError: true);
    } else {
      _showSnack(context, 'Terhubung ke CozyLife Cloud.');
    }
  }

  Future<void> _handleViewStats(
    BuildContext context,
    SmartSocket socket,
  ) async {
    if (!controller.hasCloudConfig) {
      await _handleCloudAuth(context);
      if (!context.mounted || !controller.hasCloudConfig) return;
    }

    _showSnack(context, 'Memuat statistik energi ${socket.name}...');
    final res = await controller.fetchSocketEnergyStats(socket.id);
    if (!context.mounted) return;

    if (res.stats == null) {
      _showSnack(
        context,
        res.error ?? 'Gagal mengambil statistik energi.',
        isError: true,
      );
      return;
    }

    await showEnergyStatsSheet(
      context,
      socket: socket,
      stats: res.stats!,
      logs: res.logs,
    );
  }

  Future<void> _handleRelocateOffline(BuildContext context) async {
    final relocated = await controller.relocateOfflineSockets();
    if (!context.mounted) return;
    if (relocated > 0) {
      _showSnack(context, '$relocated socket berhasil dilacak via MAC.');
    } else {
      _showSnack(
        context,
        'Belum ditemukan socket offline di jaringan.',
        isError: true,
      );
    }
  }

  Future<void> _handleScanLan(BuildContext context) async {
    final detectedPrefix = await controller.detectSubnetPrefix();
    if (!context.mounted) return;

    final prefix = await showScanLanDialog(
      context,
      initialPrefix: detectedPrefix,
    );
    if (prefix == null || !context.mounted) return;

    final result = await controller.scanLan(subnetPrefix: prefix);
    if (!context.mounted) return;

    _showSnack(
      context,
      'Scan selesai: ${result.totalFound} ditemukan '
      '(${result.added} baru, ${result.updated} diperbarui).',
    );
  }

  Future<void> _handleAddSocket(BuildContext context) async {
    final form = await showSocketFormDialog(context);
    if (form == null || !context.mounted) return;

    final error = await controller.addManualSocket(
      name: form.name,
      ip: form.ip,
      port: form.port,
    );
    if (error != null && context.mounted) {
      _showSnack(context, error, isError: true);
    }
  }

  Future<void> _handleEditSocket(
    BuildContext context,
    SmartSocket socket,
  ) async {
    final form = await showSocketFormDialog(context, initial: socket);
    if (form == null || !context.mounted) return;

    final error = await controller.updateSocket(
      id: socket.id,
      name: form.name,
      ip: form.ip,
      port: form.port,
    );
    if (error != null && context.mounted) {
      _showSnack(context, error, isError: true);
    }
  }

  Future<void> _handleDeleteSocket(
    BuildContext context,
    SmartSocket socket,
  ) async {
    final confirmed = await showConfirmDeleteDialog(context, socket: socket);
    if (!confirmed) return;
    await controller.removeSocket(socket.id);
    if (context.mounted) {
      _showSnack(context, '${socket.name} dihapus.');
    }
  }

  Future<void> _handleTurnAll(BuildContext context, bool turnOn) async {
    final confirmed = await showConfirmMasterActionDialog(
      context,
      turnOn: turnOn,
      count: controller.sockets.length,
    );
    if (!confirmed || !context.mounted) return;

    final failures = await controller.turnAll(turnOn);
    if (!context.mounted) return;

    if (failures > 0) {
      _showSnack(
        context,
        '$failures socket gagal merespons.',
        isError: true,
      );
    } else {
      _showSnack(
        context,
        turnOn ? 'Semua socket dinyalakan.' : 'Semua socket dimatikan.',
      );
    }
  }

  Future<void> _handleExportJson(BuildContext context) async {
    final jsonText = controller.exportStarterJson();
    await showExportStarterJsonDialog(context, jsonText: jsonText);
  }

  Future<void> _handleImportJson(BuildContext context) async {
    final raw = await showImportStarterJsonDialog(context);
    if (raw == null || !context.mounted) return;

    final error = await controller.importStarterJson(raw);
    if (!context.mounted) return;

    if (error != null) {
      _showSnack(context, error, isError: true);
    } else {
      _showSnack(
        context,
        'Starter JSON diimpor (${controller.sockets.length} socket).',
      );
    }
  }

  Future<void> _handleResetStarter(BuildContext context) async {
    final confirmed = await showConfirmResetStarterDialog(context);
    if (!confirmed || !context.mounted) return;

    await controller.resetToDefaults();
    if (context.mounted) {
      _showSnack(context, 'Daftar socket direset ke Starter JSON.');
    }
  }

  void _showSnack(
    BuildContext context,
    String message, {
    bool isError = false,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor:
              isError ? const Color(0xFFB91C1C) : const Color(0xFF161B22),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

class _SummaryBanner extends StatelessWidget {
  const _SummaryBanner({
    required this.totalCount,
    required this.onlineCount,
    required this.activeCount,
    required this.totalPowerWatts,
    required this.connectionMode,
    required this.onModeChanged,
    required this.isRefreshing,
    required this.onTurnAllOn,
    required this.onTurnAllOff,
  });

  final int totalCount;
  final int onlineCount;
  final int activeCount;
  final int totalPowerWatts;
  final SocketConnectionMode connectionMode;
  final ValueChanged<SocketConnectionMode> onModeChanged;
  final bool isRefreshing;
  final VoidCallback? onTurnAllOn;
  final VoidCallback? onTurnAllOff;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF161B22), Color(0xFF0D1117)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _SummaryStat(
                  label: 'Nyala',
                  value: '$activeCount / $totalCount',
                  valueColor: const Color(0xFF3FB950),
                ),
              ),
              Expanded(
                child: _SummaryStat(
                  label: 'Online',
                  value: '$onlineCount / $totalCount',
                  valueColor: const Color(0xFF58A6FF),
                ),
              ),
              Expanded(
                child: _SummaryStat(
                  label: 'Total Daya',
                  value: '$totalPowerWatts W',
                  valueColor: const Color(0xFFF59E0B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<SocketConnectionMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: SocketConnectionMode.auto,
                  label: Text('Auto'),
                  icon: Icon(Icons.auto_awesome, size: 15),
                ),
                ButtonSegment(
                  value: SocketConnectionMode.localOnly,
                  label: Text('Wi-Fi'),
                  icon: Icon(Icons.wifi, size: 15),
                ),
                ButtonSegment(
                  value: SocketConnectionMode.cloudOnly,
                  label: Text('Cloud'),
                  icon: Icon(Icons.cloud_outlined, size: 15),
                ),
              ],
              selected: {connectionMode},
              onSelectionChanged: (selected) {
                if (selected.isNotEmpty) {
                  onModeChanged(selected.first);
                }
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onTurnAllOn,
                  icon: const Icon(Icons.flash_on, size: 18),
                  label: const Text('Nyalakan Semua'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF3FB950),
                    side: BorderSide(
                      color: const Color(0xFF3FB950).withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onTurnAllOff,
                  icon: const Icon(Icons.power_off_outlined, size: 18),
                  label: const Text('Matikan Semua'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFCA5A5),
                    side: BorderSide(
                      color: const Color(0xFFF85149).withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (isRefreshing) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(minHeight: 2),
          ],
        ],
      ),
    );
  }
}

class _SummaryStat extends StatelessWidget {
  const _SummaryStat({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0xFF8B949E)),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _CloudErrorBanner extends StatelessWidget {
  const _CloudErrorBanner({
    required this.message,
    required this.onLogin,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onLogin;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF7F1D1D).withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFF85149).withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 18, color: Color(0xFFFCA5A5)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFECACA)),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onLogin,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF58A6FF),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Login Cloud', style: TextStyle(fontSize: 12)),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Coba Lagi', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class _ScanProgressBanner extends StatelessWidget {
  const _ScanProgressBanner({
    required this.scanned,
    required this.total,
    this.isRelocating = false,
  });

  final int scanned;
  final int total;
  final bool isRelocating;

  @override
  Widget build(BuildContext context) {
    final progress = total > 0 ? scanned / total : 0.0;
    final label = isRelocating
        ? 'Melacak IP baru via MAC address... ($scanned / $total host)'
        : 'Memindai jaringan lokal... ($scanned / $total host)';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF58A6FF).withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Color(0xFFBAE6FD)),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress),
        ],
      ),
    );
  }
}

class _EmptySocketsView extends StatelessWidget {
  const _EmptySocketsView({
    required this.onScan,
    required this.onAddManual,
  });

  final VoidCallback onScan;
  final VoidCallback onAddManual;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.power_off_outlined,
              size: 56,
              color: Color(0xFF8B949E),
            ),
            const SizedBox(height: 12),
            const Text(
              'Belum ada Smart Socket terdaftar',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Scan jaringan Wi-Fi atau masukkan IP lokal perangkat CozyLife secara manual.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF8B949E)),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onScan,
                  icon: const Icon(Icons.radar),
                  label: const Text('Scan Wi-Fi'),
                ),
                OutlinedButton.icon(
                  onPressed: onAddManual,
                  icon: const Icon(Icons.add),
                  label: const Text('Tambah Manual'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

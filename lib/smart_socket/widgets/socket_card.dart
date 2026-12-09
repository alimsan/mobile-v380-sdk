import 'package:flutter/material.dart';

import '../models/smart_socket.dart';

/// Kartu status dan kontrol untuk satu perangkat CozyLife Smart Socket.
class SocketCard extends StatelessWidget {
  const SocketCard({
    super.key,
    required this.socket,
    required this.onToggle,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
    this.onRelocate,
    this.onViewStats,
  });

  final SmartSocket socket;
  final VoidCallback onToggle;
  final VoidCallback onRefresh;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onRelocate;
  final VoidCallback? onViewStats;

  static const Color _emerald = Color(0xFF3FB950);
  static const Color _amber = Color(0xFFF59E0B);
  static const Color _rose = Color(0xFFF85149);
  static const Color _surface = Color(0xFF161B22);

  @override
  Widget build(BuildContext context) {
    final isActive = socket.isOnline && socket.isOn;
    final borderColor = !socket.isOnline
        ? _rose.withValues(alpha: 0.35)
        : isActive
            ? _emerald.withValues(alpha: 0.6)
            : Colors.white.withValues(alpha: 0.08);

    final statusColor = !socket.isOnline
        ? _rose
        : isActive
            ? _emerald
            : const Color(0xFF94A3B8);

    final statusLabel = !socket.isOnline
        ? 'Offline'
        : isActive
            ? 'Menyala'
            : 'Mati';

    return Card(
      color: _surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor, width: isActive ? 1.5 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    boxShadow: isActive
                        ? [
                            BoxShadow(
                              color: _emerald.withValues(alpha: 0.55),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        socket.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _subtitleText(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                if (socket.rssi != null) ...[
                  _RssiBadge(rssi: socket.rssi!),
                  const SizedBox(width: 4),
                ],
                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.more_vert,
                    color: Color(0xFF94A3B8),
                    size: 20,
                  ),
                  color: const Color(0xFF161B22),
                  onSelected: (value) {
                    if (value == 'edit') onEdit();
                    if (value == 'refresh') onRefresh();
                    if (value == 'delete') onDelete();
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('Ubah Nama / IP'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'refresh',
                      child: Row(
                        children: [
                          Icon(Icons.refresh, size: 18),
                          SizedBox(width: 10),
                          Text('Cek Ulang'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 18, color: _rose),
                          SizedBox(width: 10),
                          Text('Hapus', style: TextStyle(color: _rose)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              statusLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ),
                          if (socket.dataSource != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: (socket.dataSource == 'cloud'
                                        ? const Color(0xFF38BDF8)
                                        : _emerald)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                socket.dataSource == 'cloud'
                                    ? 'Cloud'
                                    : 'Wi-Fi',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: socket.dataSource == 'cloud'
                                      ? const Color(0xFF38BDF8)
                                      : _emerald,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (socket.lastUpdated != null && socket.isOnline) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Update ${_formatTime(socket.lastUpdated!)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                _PowerButton(
                  key: ValueKey('power_btn_${socket.id}'),
                  isOn: socket.isOn,
                  isOnline: socket.isOnline,
                  isBusy: socket.isBusy,
                  label: socket.name,
                  onTap: onToggle,
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (socket.isOnline && socket.hasMeteringData)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D1117).withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _MetricItem(
                      icon: Icons.bolt,
                      iconColor: _amber,
                      label: 'Daya',
                      value: '${socket.powerWatts ?? 0} W',
                    ),
                    _MetricItem(
                      icon: Icons.electric_meter_outlined,
                      iconColor: const Color(0xFF38BDF8),
                      label: 'Tegangan',
                      value: '${socket.voltageVolts ?? 0} V',
                    ),
                    _MetricItem(
                      icon: Icons.waves,
                      iconColor: _emerald,
                      label: 'Arus',
                      value: _formatCurrent(socket.currentMa),
                    ),
                  ],
                ),
              )
            else if (!socket.isOnline)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _rose.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        socket.lastError ??
                            'Perangkat tidak terjangkau di Wi-Fi lokal.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFFCA5A5),
                        ),
                      ),
                    ),
                    if (onRelocate != null &&
                        (socket.mac != null || socket.did != null)) ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: onRelocate,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF38BDF8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.radar, size: 15),
                        label: const Text(
                          'Lacak via MAC',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (socket.energyStats != null ||
                (onViewStats != null &&
                    socket.did != null &&
                    socket.did!.isNotEmpty)) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      socket.energyStats != null
                          ? 'Hari ini ${socket.energyStats!.todayKwh.toStringAsFixed(2)} kWh • Bulan ${socket.energyStats!.monthKwh.toStringAsFixed(2)} kWh'
                          : 'Data pemakaian kWh tersedia via Cloud',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                  if (onViewStats != null &&
                      socket.did != null &&
                      socket.did!.isNotEmpty)
                    TextButton.icon(
                      onPressed: onViewStats,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF38BDF8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.bar_chart, size: 16),
                      label: const Text(
                        'Statistik kWh',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _subtitleText() {
    final mac = socket.formattedMac;
    if (mac == null || mac.length < 5) return socket.ip;
    final shortMac = mac.substring(mac.length - 5).toUpperCase();
    return '${socket.ip} • $shortMac';
  }

  static String _formatCurrent(int? currentMa) {
    if (currentMa == null) return '0 mA';
    if (currentMa >= 1000) {
      return '${(currentMa / 1000).toStringAsFixed(2)} A';
    }
    return '$currentMa mA';
  }

  static String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}

class _PowerButton extends StatelessWidget {
  const _PowerButton({
    super.key,
    required this.isOn,
    required this.isOnline,
    required this.isBusy,
    required this.label,
    required this.onTap,
  });

  final bool isOn;
  final bool isOnline;
  final bool isBusy;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = isOnline && isOn;
    final bgColor = active
        ? const Color(0xFF3FB950)
        : const Color(0xFF21262D);
    final fgColor = active ? const Color(0xFF06281E) : Colors.white;

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: 'Tombol power $label',
      toggled: isOn,
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: isBusy ? null : onTap,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 96,
            height: 44,
            child: Center(
              child: isBusy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(fgColor),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.power_settings_new, size: 19, color: fgColor),
                        const SizedBox(width: 6),
                        Text(
                          isOn ? 'ON' : 'OFF',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: fgColor,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricItem extends StatelessWidget {
  const _MetricItem({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: iconColor),
        const SizedBox(width: 5),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                color: Color(0xFF94A3B8),
              ),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RssiBadge extends StatelessWidget {
  const _RssiBadge({required this.rssi});

  final int rssi;

  @override
  Widget build(BuildContext context) {
    final color = rssi >= -60
        ? const Color(0xFF10B981)
        : rssi >= -75
            ? const Color(0xFFF59E0B)
            : const Color(0xFFEF4444);

    return Tooltip(
      message: 'Sinyal Wi-Fi: $rssi dBm',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.wifi, size: 15, color: color),
          const SizedBox(width: 3),
          Text(
            '$rssi',
            style: TextStyle(fontSize: 11, color: color),
          ),
        ],
      ),
    );
  }
}

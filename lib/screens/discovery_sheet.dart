import 'package:flutter/material.dart';
import '../controllers/camera_list_controller.dart';
import '../models/camera_config.dart';
import '../models/discovered_device.dart';
import 'camera_form_dialog.dart';

class DiscoverySheet extends StatefulWidget {
  final CameraListController listController;
  final Future<void> Function(CameraConfig config) onSaveCamera;

  const DiscoverySheet({
    super.key,
    required this.listController,
    required this.onSaveCamera,
  });

  @override
  State<DiscoverySheet> createState() => _DiscoverySheetState();
}

class _DiscoverySheetState extends State<DiscoverySheet> {
  List<DiscoveredDevice> _devices = [];
  bool _scanning = true;

  @override
  void initState() {
    super.initState();
    _runScan();
  }

  Future<void> _runScan() async {
    setState(() => _scanning = true);
    final found = await widget.listController.scanLan();
    if (!mounted) return;
    setState(() {
      _devices = found;
      _scanning = false;
    });
  }

  Future<void> _handleDeviceTap(DiscoveredDevice dev) async {
    final existing = widget.listController.findMatchingCamera(dev);
    if (existing != null) {
      final updated = existing.copyWith(ip: dev.ip, port: dev.port, mac: dev.mac);
      await widget.onSaveCamera(updated);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('IP ${updated.name} diperbarui ke ${dev.ip}')),
      );
      Navigator.of(context).pop();
      return;
    }

    final created = await showDialog<CameraConfig>(
      context: context,
      builder: (_) => CameraFormDialog(
        initial: CameraConfig(
          id: 'cam_${dev.deviceId}',
          name: 'CCTV ${dev.deviceId}',
          ip: dev.ip,
          port: dev.port,
          deviceId: dev.deviceId,
          mac: dev.mac,
        ),
      ),
    );

    if (created != null) {
      await widget.onSaveCamera(created);
      if (!mounted) return;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.radar_rounded, color: Color(0xFF58A6FF)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Scan Kamera V380 di LAN',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: _scanning ? null : _runScan,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_scanning)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('Mencari kamera via UDP 10008...'),
                  ],
                ),
              )
            else if (_devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Tidak ada kamera yang merespons broadcast LAN. Pastikan HP berada di WiFi yang sama dengan kamera.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF8B949E)),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _devices.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final dev = _devices[index];
                    final matched =
                        widget.listController.findMatchingCamera(dev);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFF21262D),
                        child: Icon(
                          Icons.videocam_rounded,
                          color: Color(0xFF3FB950),
                        ),
                      ),
                      title: Text(
                        matched != null
                            ? '${matched.name} (${dev.ip})'
                            : '${dev.ip}:${dev.port}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'ID: ${dev.deviceId}  •  MAC: ${dev.mac}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: () => _handleDeviceTap(dev),
                        child: Text(matched != null ? 'Sinkronkan' : 'Tambah'),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import '../controllers/camera_list_controller.dart';
import '../controllers/thumbnail_manager.dart';
import '../icam365/icam365_cloud_dialog.dart';
import '../models/camera_config.dart';
import '../widgets/camera_starter_dialogs.dart';
import '../widgets/camera_tile_card.dart';
import 'camera_form_dialog.dart';
import 'discovery_sheet.dart';
import 'live_view_screen.dart';
import 'playback_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final CameraListController _listController = CameraListController();
  final ThumbnailManager _thumbnailManager = ThumbnailManager();
  bool _twoColumnGrid = false;
  bool _inLiveView = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCameras();
  }

  Future<void> _initCameras() async {
    await _listController.init();
    if (!mounted) return;
    await _thumbnailManager.checkAndRefresh(_listController.cameras);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_inLiveView &&
        !_listController.isLoading) {
      _thumbnailManager.checkAndRefresh(_listController.cameras);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _thumbnailManager.dispose();
    _listController.dispose();
    super.dispose();
  }

  Future<CameraConfig?> _openForm([CameraConfig? existing]) async {
    final result = await showDialog<CameraConfig>(
      context: context,
      builder: (_) => CameraFormDialog(
        initial: existing,
        onDelete: existing == null
            ? null
            : () async {
                await _listController.removeCamera(existing.id);
                await _thumbnailManager.deleteCameraThumbnail(existing.id);
                if (_inLiveView && mounted) {
                  Navigator.of(context).maybePop();
                }
              },
      ),
    );
    if (result != null) {
      await _listController.addOrUpdateCamera(result);
      if (!_inLiveView) {
        await _thumbnailManager.refreshSingle(result);
      }
    }
    return result;
  }

  Future<void> _openDiscovery() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161B22),
      isScrollControlled: true,
      builder: (_) => DiscoverySheet(
        listController: _listController,
        onSaveCamera: (cfg) async {
          await _listController.addOrUpdateCamera(cfg);
          await _thumbnailManager.refreshSingle(cfg);
        },
      ),
    );
  }

  Future<void> _openLiveView(CameraConfig cam) async {
    _inLiveView = true;
    await _thumbnailManager.pauseForLiveView();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveViewScreen(
          initialCamera: cam,
          initialThumbnail: _thumbnailManager.stateFor(cam.id).info,
          onEditCamera: (current) => _openForm(current),
          onThumbnailCaptured: (jpegBytes) =>
              _thumbnailManager.saveExternalThumbnail(cam.id, jpegBytes),
        ),
      ),
    );
    _inLiveView = false;
    if (mounted) {
      _thumbnailManager.resumeFromLiveView(_listController.cameras);
    }
  }

  Future<void> _openPlayback(CameraConfig cam) async {
    if (cam.useCustomRtsp || cam.isIcam365) return;
    _inLiveView = true;
    await _thumbnailManager.pauseForLiveView();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaybackScreen(camera: cam),
      ),
    );
    _inLiveView = false;
    if (mounted) {
      _thumbnailManager.resumeFromLiveView(_listController.cameras);
    }
  }

  Future<void> _openIcamCloudDialog() async {
    final res = await showIcam365CloudDialog(
      context,
      isAuthenticated: _listController.isIcamCloudAuthenticated,
      hasEnvConfig: _listController.hasIcamEnvConfig,
      currentEmail: _listController.cloudSession?.email,
      cloudError: _listController.cloudError,
    );
    if (res == null || !mounted) return;

    String? err;
    String okMsg = 'Sinkronisasi iCam365 selesai.';
    if (res.isLogout) {
      await _listController.logoutIcam365();
      okMsg = 'Berhasil logout dari iCam365 Cloud.';
    } else if (res.isSyncOnly) {
      err = await _listController.syncIcam365Cameras();
    } else if (res.token != null) {
      err = await _listController.loginIcam365WithToken(res.token!);
      okMsg = 'Token tersimpan dan kamera iCam365 disinkronkan.';
    } else if (res.email != null && res.password != null) {
      err = await _listController.loginIcam365(res.email!, res.password!);
      okMsg = 'Login iCam365 berhasil! Kamera disinkronkan.';
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(err ?? okMsg)),
    );
    if (err == null && !res.isLogout && !_inLiveView) {
      await _thumbnailManager.checkAndRefresh(_listController.cameras);
    }
  }

  Future<void> _handleStarterMenuAction(String action) async {
    if (action == 'export') {
      await showExportCameraStarterJsonDialog(
        context,
        jsonText: _listController.exportStarterJson(),
      );
    } else if (action == 'import') {
      final raw = await showImportCameraStarterJsonDialog(context);
      if (raw == null || !mounted) return;
      try {
        final count = await _listController.importStarterJson(raw);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$count kamera diimpor dari Starter JSON.')),
        );
        if (!_inLiveView) {
          await _thumbnailManager.checkAndRefresh(_listController.cameras);
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal import JSON: $e')),
        );
      }
    } else if (action == 'reset') {
      final ok = await showConfirmResetCameraStarterDialog(context);
      if (!ok || !mounted) return;
      await _listController.resetToStarterJson();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Konfigurasi kamera direset ke starter.')),
      );
      if (!_inLiveView) {
        await _thumbnailManager.checkAndRefresh(_listController.cameras);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_listController, _thumbnailManager]),
      builder: (context, _) {
        final cameras = _listController.cameras;

        return Scaffold(
          backgroundColor: const Color(0xFF0D1117),
          appBar: AppBar(
            backgroundColor: const Color(0xFF161B22),
            titleSpacing: 10,
            title: const Row(
              children: [
                Icon(Icons.shield_outlined, color: Color(0xFF3FB950), size: 19),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'CCTV380 Local',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Cloud iCam365 (Rundy)',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 38),
                icon: _listController.isCloudSyncing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _listController.isIcamCloudAuthenticated
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_outlined,
                        size: 20,
                        color: _listController.isIcamCloudAuthenticated
                            ? const Color(0xFF3FB950)
                            : null,
                      ),
                onPressed: _openIcamCloudDialog,
              ),
              IconButton(
                tooltip: _twoColumnGrid ? 'Tampilan 1 Kolom' : 'Tampilan 2 Kolom',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 38),
                icon: Icon(
                  _twoColumnGrid
                      ? Icons.view_agenda_outlined
                      : Icons.grid_view_rounded,
                  size: 20,
                ),
                onPressed: () =>
                    setState(() => _twoColumnGrid = !_twoColumnGrid),
              ),
              IconButton(
                tooltip: 'Perbarui semua thumbnail',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 38),
                icon: const Icon(Icons.sync_rounded, size: 20),
                onPressed: () => _thumbnailManager.checkAndRefresh(
                  _listController.cameras,
                  forceAll: true,
                ),
              ),
              IconButton(
                tooltip: 'Scan LAN',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 38),
                icon: const Icon(Icons.radar_rounded, size: 20),
                onPressed: _openDiscovery,
              ),
              IconButton(
                tooltip: 'Tambah kamera',
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 38),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                onPressed: () => _openForm(),
              ),
              PopupMenuButton<String>(
                tooltip: 'Starter JSON & Opsi',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 38),
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                color: const Color(0xFF161B22),
                onSelected: _handleStarterMenuAction,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'export',
                    child: Text('Export Starter JSON'),
                  ),
                  PopupMenuItem(
                    value: 'import',
                    child: Text('Import Starter JSON'),
                  ),
                  PopupMenuItem(
                    value: 'reset',
                    child: Text('Reset ke Starter JSON'),
                  ),
                ],
              ),
            ],
          ),
          body: _listController.isLoading
              ? const Center(child: CircularProgressIndicator())
              : cameras.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_off_outlined,
                            size: 48,
                            color: Color(0xFF8B949E),
                          ),
                          const SizedBox(height: 12),
                          const Text('Belum ada kamera tersimpan'),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _openDiscovery,
                            icon: const Icon(Icons.radar_rounded),
                            label: const Text('Scan Kamera di LAN'),
                          ),
                        ],
                      ),
                    )
                  : _twoColumnGrid
                      ? GridView.builder(
                          padding: const EdgeInsets.all(10),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                            childAspectRatio: 1.05,
                          ),
                          itemCount: cameras.length,
                          itemBuilder: (context, index) =>
                              _buildTile(cameras[index]),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: cameras.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) =>
                              _buildTile(cameras[index]),
                        ),
        );
      },
    );
  }

  Widget _buildTile(CameraConfig cam) {
    return CameraTileCard(
      config: cam,
      thumbnailState: _thumbnailManager.stateFor(cam.id),
      onEdit: () => _openForm(cam),
      onOpenLive: () => _openLiveView(cam),
      onOpenPlayback:
          (cam.useCustomRtsp || cam.isIcam365) ? null : () => _openPlayback(cam),
      onRefreshThumbnail: () => _thumbnailManager.refreshSingle(cam),
    );
  }
}

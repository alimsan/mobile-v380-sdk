import 'package:flutter/material.dart';
import '../icam365/icam365_stream_client.dart';
import '../models/camera_config.dart';
import '../protocol/v380_client.dart';
import '../protocol/v380_cloud_dispatch.dart';

class CameraFormDialog extends StatefulWidget {
  final CameraConfig? initial;
  final VoidCallback? onDelete;

  const CameraFormDialog({
    super.key,
    this.initial,
    this.onDelete,
  });

  @override
  State<CameraFormDialog> createState() => _CameraFormDialogState();
}

class _CameraFormDialogState extends State<CameraFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _ipCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _deviceIdCtrl;
  late final TextEditingController _macCtrl;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _rtspCtrl;
  late final TextEditingController _thumbSecCtrl;
  late final TextEditingController _cloudDeviceIdCtrl;
  late final TextEditingController _cloudSignalCtrl;

  bool _hdQuality = true;
  bool _useCustomRtsp = false;
  CameraProvider _provider = CameraProvider.v380;
  ConnectionMode _connectionMode = ConnectionMode.auto;
  bool _obscurePassword = true;
  bool _testingLogin = false;
  bool? _testSuccess;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _provider = c?.provider ?? CameraProvider.v380;
    _nameCtrl = TextEditingController(text: c?.name ?? 'CCTV Baru');
    _ipCtrl = TextEditingController(text: c?.ip ?? '192.168.1.');
    _portCtrl = TextEditingController(
      text: '${c?.port ?? (_provider == CameraProvider.icam365 ? 9000 : 8800)}',
    );
    _deviceIdCtrl = TextEditingController(
      text: c != null && c.deviceId > 0 ? '${c.deviceId}' : '',
    );
    _macCtrl = TextEditingController(text: c?.mac ?? '');
    _usernameCtrl = TextEditingController(text: c?.username ?? 'admin');
    _passwordCtrl = TextEditingController(text: c?.password ?? '');
    _rtspCtrl = TextEditingController(text: c?.customRtspUrl ?? '');
    _thumbSecCtrl = TextEditingController(
      text:
          '${c?.thumbnailCaptureSeconds ?? CameraConfig.defaultThumbnailCaptureSeconds}',
    );
    _cloudDeviceIdCtrl = TextEditingController(text: c?.cloudDeviceId ?? '');
    _cloudSignalCtrl =
        TextEditingController(text: c?.cloudSignalConfig ?? '');
    _hdQuality = c?.hdQuality ?? true;
    _useCustomRtsp = c?.useCustomRtsp ?? false;
    _connectionMode = c?.connectionMode ?? ConnectionMode.auto;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _deviceIdCtrl.dispose();
    _macCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _rtspCtrl.dispose();
    _thumbSecCtrl.dispose();
    _cloudDeviceIdCtrl.dispose();
    _cloudSignalCtrl.dispose();
    super.dispose();
  }

  Future<void> _testLogin() async {
    if (!_formKey.currentState!.validate() || _testingLogin) return;
    setState(() {
      _testingLogin = true;
      _testSuccess = null;
      _testMessage = 'Menghubungi kamera...';
    });

    if (_provider == CameraProvider.icam365) {
      final res = await Icam365StreamClient.testSignaling(
        deviceUuid: _cloudDeviceIdCtrl.text.trim(),
        cloudSignalConfig: _cloudSignalCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _testingLogin = false;
        _testSuccess = res.success;
        _testMessage = res.message;
      });
      return;
    }

    final ip = _ipCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 8800;
    final devId = int.tryParse(_deviceIdCtrl.text.trim()) ?? 0;
    final user =
        _usernameCtrl.text.trim().isEmpty ? 'admin' : _usernameCtrl.text.trim();
    final pass = _passwordCtrl.text;
    final quality = _hdQuality ? 1 : 0;

    AuthResult res = const AuthResult(
      success: false,
      message: 'Tidak ada jalur koneksi tersedia.',
    );
    String routeLabel = 'LAN';

    if (_connectionMode != ConnectionMode.cloudRelay && ip.isNotEmpty) {
      final lanClient = V380Client(
        ip: ip,
        port: port,
        deviceId: devId,
        username: user,
        password: pass,
        streamQuality: quality,
        useCloudRelay: false,
      );
      res = await lanClient.getAuthTicket(
        connectTimeout: _connectionMode == ConnectionMode.auto
            ? const Duration(milliseconds: 2200)
            : const Duration(seconds: 5),
      );
    }

    if (!res.success &&
        !res.isFatalAuthError &&
        _connectionMode != ConnectionMode.lanOnly &&
        mounted) {
      setState(() => _testMessage = 'Mencari server Cloud Relay...');
      final relays = await V380CloudDispatch.fetchRelayIps(devId);
      for (final relayIp in relays) {
        if (!mounted) return;
        setState(
          () => _testMessage = 'Menguji Cloud Relay ($relayIp)...',
        );
        final relayClient = V380Client(
          ip: relayIp,
          port: port,
          deviceId: devId,
          username: user,
          password: pass,
          streamQuality: quality,
          useCloudRelay: true,
        );
        res = await relayClient.getAuthTicket(
          connectTimeout: const Duration(seconds: 5),
        );
        if (res.success) {
          routeLabel = 'Cloud Relay ($relayIp)';
          break;
        }
        if (res.isFatalAuthError) break;
      }
      if (!res.success && relays.isEmpty && _connectionMode == ConnectionMode.cloudRelay) {
        res = const AuthResult(
          success: false,
          message: 'Gagal menghubungi server Cloud Relay V380.',
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _testingLogin = false;
      _testSuccess = res.success;
      _testMessage = res.success
          ? 'Login via $routeLabel berhasil! (ver=${res.deviceVersion}, ticket=${res.authTicket})'
          : res.message;
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final devId = int.tryParse(_deviceIdCtrl.text.trim()) ?? 0;
    final defaultPort = _provider == CameraProvider.icam365 ? 9000 : 8800;
    final port = int.tryParse(_portCtrl.text.trim()) ?? defaultPort;
    final cloudUuid = _cloudDeviceIdCtrl.text.trim();
    final thumbSec = (int.tryParse(_thumbSecCtrl.text.trim()) ??
            CameraConfig.defaultThumbnailCaptureSeconds)
        .clamp(
      CameraConfig.minThumbnailCaptureSeconds,
      CameraConfig.maxThumbnailCaptureSeconds,
    );
    final id = widget.initial?.id ??
        (_provider == CameraProvider.icam365 && cloudUuid.isNotEmpty
            ? 'icam_$cloudUuid'
            : 'cam_${devId > 0 ? devId : DateTime.now().millisecondsSinceEpoch}');

    Navigator.of(context).pop(
      CameraConfig(
        id: id,
        name: _nameCtrl.text.trim(),
        ip: _ipCtrl.text.trim(),
        port: port,
        deviceId: _provider == CameraProvider.icam365 ? 0 : devId,
        mac: _macCtrl.text.trim(),
        username: _usernameCtrl.text.trim().isEmpty
            ? 'admin'
            : _usernameCtrl.text.trim(),
        password: _passwordCtrl.text,
        hdQuality: _hdQuality,
        useCustomRtsp: _useCustomRtsp,
        customRtspUrl: _rtspCtrl.text.trim(),
        thumbnailCaptureSeconds: thumbSec,
        connectionMode: _connectionMode,
        provider: _provider,
        cloudDeviceId: cloudUuid,
        cloudSignalConfig: _cloudSignalCtrl.text.trim(),
        coverImageUrl: widget.initial?.coverImageUrl ?? '',
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final camName = widget.initial?.name.trim().isNotEmpty == true
        ? widget.initial!.name.trim()
        : 'kamera ini';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF161B22),
        title: const Text('Hapus Kamera?'),
        content: Text(
          'Yakin ingin menghapus "$camName"? Data kamera dan thumbnail tersimpan akan dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF85149),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.of(context).pop();
      widget.onDelete?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initial != null;
    return AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(isEdit ? 'Edit Kamera' : 'Tambah Kamera'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nama Kamera'),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                ),
                const SizedBox(height: 10),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Gunakan RTSP URL Custom'),
                  subtitle: const Text(
                    'Biarkan mati untuk mode langsung V380 port 8800',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: _useCustomRtsp,
                  onChanged: (v) => setState(() => _useCustomRtsp = v),
                ),
                if (_useCustomRtsp) ...[
                  TextFormField(
                    controller: _rtspCtrl,
                    decoration: const InputDecoration(
                      labelText: 'RTSP URL',
                      hintText: 'rtsp://admin:pass@192.168.1.100:554/live',
                    ),
                    validator: (v) {
                      if (_useCustomRtsp && (v == null || v.trim().isEmpty)) {
                        return 'Masukkan URL RTSP';
                      }
                      return null;
                    },
                  ),
                ] else ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          avatar: const Icon(Icons.videocam_outlined, size: 16),
                          label: const Text('V380'),
                          selected: _provider == CameraProvider.v380,
                          onSelected: (_) {
                            setState(() {
                              _provider = CameraProvider.v380;
                              if (_portCtrl.text.trim() == '9000') {
                                _portCtrl.text = '8800';
                              }
                            });
                          },
                        ),
                        ChoiceChip(
                          avatar: const Icon(Icons.cloud_outlined, size: 16),
                          label: const Text('iCam365 / Rundy'),
                          selected: _provider == CameraProvider.icam365,
                          onSelected: (_) {
                            setState(() {
                              _provider = CameraProvider.icam365;
                              if (_portCtrl.text.trim() == '8800') {
                                _portCtrl.text = '9000';
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _ipCtrl,
                          decoration: InputDecoration(
                            labelText: _provider == CameraProvider.icam365
                                ? 'IP LAN (Opsional)'
                                : 'IP Kamera (LAN)',
                          ),
                          validator: (v) {
                            if (_provider == CameraProvider.v380 &&
                                _connectionMode == ConnectionMode.lanOnly &&
                                (v == null || v.trim().isEmpty)) {
                              return 'Wajib diisi untuk mode LAN';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_provider == CameraProvider.v380) ...[
                    TextFormField(
                      controller: _deviceIdCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Device ID V380',
                        hintText: 'Contoh: 12345678',
                      ),
                      validator: (v) {
                        if (_useCustomRtsp ||
                            _provider != CameraProvider.v380) {
                          return null;
                        }
                        final parsed = int.tryParse((v ?? '').trim());
                        if (parsed == null || parsed <= 0) {
                          return 'Masukkan Device ID angka yang valid';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _usernameCtrl,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                  ] else ...[
                    TextFormField(
                      controller: _cloudDeviceIdCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Device UUID (iCam365)',
                        hintText: 'Contoh: ABCD1234EFGH',
                      ),
                      validator: (v) {
                        if (!_useCustomRtsp &&
                            _provider == CameraProvider.icam365 &&
                            (v == null || v.trim().isEmpty)) {
                          return 'Masukkan Device UUID iCam365';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _cloudSignalCtrl,
                      maxLines: 2,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Signal Config (tgwebrtc2)',
                        helperText:
                            'Otomatis terisi saat Login Cloud iCam365',
                      ),
                      validator: (v) {
                        if (!_useCustomRtsp &&
                            _provider == CameraProvider.icam365 &&
                            (v == null || v.trim().isEmpty)) {
                          return 'Signal config wajib diisi atau sinkronkan via Cloud';
                        }
                        return null;
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Password Kamera',
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_rounded
                              : Icons.visibility_off_rounded,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<ConnectionMode>(
                    initialValue: _connectionMode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Mode Koneksi',
                      helperText: 'Auto memakai LAN di rumah & Cloud Relay di luar',
                      helperMaxLines: 2,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: ConnectionMode.auto,
                        child: Text('Auto (LAN -> Cloud)'),
                      ),
                      DropdownMenuItem(
                        value: ConnectionMode.lanOnly,
                        child: Text('LAN Saja'),
                      ),
                      DropdownMenuItem(
                        value: ConnectionMode.cloudRelay,
                        child: Text('Cloud Relay'),
                      ),
                    ],
                    onChanged: (mode) {
                      if (mode != null) {
                        setState(() => _connectionMode = mode);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Kualitas HD'),
                    subtitle: const Text(
                      'Matikan untuk SD jika WiFi lambat',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _hdQuality,
                    onChanged: (v) => setState(() => _hdQuality = v),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _testingLogin ? null : _testLogin,
                      icon: _testingLogin
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.verified_user_outlined, size: 16),
                      label: Text(_testingLogin ? 'Menguji...' : 'Tes Login'),
                    ),
                  ),
                  if (_testMessage != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (_testSuccess == true
                                ? const Color(0xFF238636)
                                : _testSuccess == false
                                    ? const Color(0xFFF85149)
                                    : const Color(0xFF30363D))
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _testSuccess == true
                              ? const Color(0xFF3FB950)
                              : _testSuccess == false
                                  ? const Color(0xFFF85149)
                                  : const Color(0xFF8B949E),
                        ),
                      ),
                      child: Text(
                        _testMessage!,
                        style: TextStyle(
                          fontSize: 12,
                          color: _testSuccess == true
                              ? const Color(0xFF3FB950)
                              : _testSuccess == false
                                  ? const Color(0xFFFF7B72)
                                  : const Color(0xFFC9D1D9),
                        ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 10),
                TextFormField(
                  controller: _thumbSecCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Durasi Ambil Thumbnail (detik)',
                    helperText:
                        'Batas maksimal ambil thumbnail (${CameraConfig.minThumbnailCaptureSeconds}-${CameraConfig.maxThumbnailCaptureSeconds} detik, berhenti otomatis begitu gambar siap)',
                    helperMaxLines: 2,
                  ),
                  validator: (v) {
                    final parsed = int.tryParse((v ?? '').trim());
                    if (parsed == null ||
                        parsed < CameraConfig.minThumbnailCaptureSeconds ||
                        parsed > CameraConfig.maxThumbnailCaptureSeconds) {
                      return 'Masukkan angka ${CameraConfig.minThumbnailCaptureSeconds}-${CameraConfig.maxThumbnailCaptureSeconds} detik';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      ),
      actions: [
        if (isEdit && widget.onDelete != null)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFF85149),
            ),
            onPressed: _confirmDelete,
            child: const Text('Hapus'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import '../models/camera_config.dart';
import '../protocol/v380_client.dart';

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

  bool _hdQuality = true;
  bool _useCustomRtsp = false;
  bool _obscurePassword = true;
  bool _testingLogin = false;
  bool? _testSuccess;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _nameCtrl = TextEditingController(text: c?.name ?? 'CCTV Baru');
    _ipCtrl = TextEditingController(text: c?.ip ?? '192.168.1.');
    _portCtrl = TextEditingController(text: '${c?.port ?? 8800}');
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
    _hdQuality = c?.hdQuality ?? true;
    _useCustomRtsp = c?.useCustomRtsp ?? false;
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
    super.dispose();
  }

  Future<void> _testLogin() async {
    if (!_formKey.currentState!.validate() || _testingLogin) return;
    setState(() {
      _testingLogin = true;
      _testSuccess = null;
      _testMessage = 'Menghubungi kamera...';
    });

    final client = V380Client(
      ip: _ipCtrl.text.trim(),
      port: int.tryParse(_portCtrl.text.trim()) ?? 8800,
      deviceId: int.tryParse(_deviceIdCtrl.text.trim()) ?? 0,
      username: _usernameCtrl.text.trim().isEmpty
          ? 'admin'
          : _usernameCtrl.text.trim(),
      password: _passwordCtrl.text,
      streamQuality: _hdQuality ? 1 : 0,
    );

    final res = await client.getAuthTicket();
    if (!mounted) return;
    setState(() {
      _testingLogin = false;
      _testSuccess = res.success;
      _testMessage = res.success
          ? 'Login berhasil! (ver=${res.deviceVersion}, ticket=${res.authTicket})'
          : res.message;
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final devId = int.tryParse(_deviceIdCtrl.text.trim()) ?? 0;
    final port = int.tryParse(_portCtrl.text.trim()) ?? 8800;
    final thumbSec = (int.tryParse(_thumbSecCtrl.text.trim()) ??
            CameraConfig.defaultThumbnailCaptureSeconds)
        .clamp(
      CameraConfig.minThumbnailCaptureSeconds,
      CameraConfig.maxThumbnailCaptureSeconds,
    );
    final id = widget.initial?.id ??
        'cam_${devId > 0 ? devId : DateTime.now().millisecondsSinceEpoch}';

    Navigator.of(context).pop(
      CameraConfig(
        id: id,
        name: _nameCtrl.text.trim(),
        ip: _ipCtrl.text.trim(),
        port: port,
        deviceId: devId,
        mac: _macCtrl.text.trim(),
        username: _usernameCtrl.text.trim().isEmpty
            ? 'admin'
            : _usernameCtrl.text.trim(),
        password: _passwordCtrl.text,
        hdQuality: _hdQuality,
        useCustomRtsp: _useCustomRtsp,
        customRtspUrl: _rtspCtrl.text.trim(),
        thumbnailCaptureSeconds: thumbSec,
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
      title: Text(isEdit ? 'Edit Kamera' : 'Tambah Kamera'),
      content: SizedBox(
        width: 420,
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
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _ipCtrl,
                          decoration:
                              const InputDecoration(labelText: 'IP Kamera'),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Wajib diisi'
                              : null,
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
                  TextFormField(
                    controller: _deviceIdCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Device ID V380',
                      hintText: 'Contoh: 12345678',
                    ),
                    validator: (v) {
                      if (_useCustomRtsp) return null;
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
                        'Lama stream saat ambil thumbnail (${CameraConfig.minThumbnailCaptureSeconds}-${CameraConfig.maxThumbnailCaptureSeconds} detik)',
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

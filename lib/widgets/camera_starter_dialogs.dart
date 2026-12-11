import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> showExportCameraStarterJsonDialog(
  BuildContext context, {
  required String jsonText,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('Starter JSON Kamera'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1117),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF30363D)),
            ),
            child: SelectableText(
              jsonText,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: Color(0xFFC9D1D9),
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
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Salin JSON'),
        ),
      ],
    ),
  );
}

Future<String?> showImportCameraStarterJsonDialog(BuildContext context) {
  final controller = TextEditingController();
  final formKey = GlobalKey<FormState>();

  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('Import Starter JSON Kamera'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Tempel JSON format {"cameras": [...]} atau array [...] untuk menambah/memperbarui kamera.',
                style: TextStyle(fontSize: 12, color: Color(0xFF8B949E)),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: controller,
                maxLines: 9,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: const InputDecoration(
                  hintText:
                      '{"cameras": [{"name": "Rundy", "provider": "icam365", "ip": "192.168.1.19", "cloudDeviceId": "..."}]}',
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'JSON tidak boleh kosong'
                    : null,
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
          icon: const Icon(Icons.paste_rounded, size: 18),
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
    ),
  );
}

Future<bool> showConfirmResetCameraStarterDialog(BuildContext context) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF161B22),
      title: const Text('Reset ke Starter JSON?'),
      content: const Text(
        'Daftar kamera akan dikembalikan ke preset .env dan assets/cameras_starter.json.',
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
    ),
  );
  return res ?? false;
}

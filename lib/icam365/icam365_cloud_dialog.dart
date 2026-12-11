import 'package:flutter/material.dart';

class Icam365CloudDialogResult {
  const Icam365CloudDialogResult.login({
    required this.email,
    required this.password,
  })  : token = null,
        isSyncOnly = false,
        isLogout = false;

  const Icam365CloudDialogResult.token(this.token)
      : email = null,
        password = null,
        isSyncOnly = false,
        isLogout = false;

  const Icam365CloudDialogResult.sync()
      : email = null,
        password = null,
        token = null,
        isSyncOnly = true,
        isLogout = false;

  const Icam365CloudDialogResult.logout()
      : email = null,
        password = null,
        token = null,
        isSyncOnly = false,
        isLogout = true;

  final String? email;
  final String? password;
  final String? token;
  final bool isSyncOnly;
  final bool isLogout;
}

Future<Icam365CloudDialogResult?> showIcam365CloudDialog(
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

  return showDialog<Icam365CloudDialogResult>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF161B22),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            title: const Row(
              children: [
                Icon(Icons.cloud_outlined, color: Color(0xFF58A6FF)),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'iCam365 / Tange Cloud',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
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
                          color: const Color(0xFF0D1117),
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
                                  ? 'Status: Terhubung ke iCam365 Cloud'
                                  : 'Status: Belum login Cloud',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isAuthenticated
                                    ? const Color(0xFF3FB950)
                                    : const Color(0xFFF59E0B),
                              ),
                            ),
                            if (currentEmail != null &&
                                currentEmail.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                'Akun: $currentEmail',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFE6EDF3),
                                ),
                              ),
                            ],
                            const SizedBox(height: 4),
                            Text(
                              hasEnvConfig
                                  ? '.env terkonfigurasi untuk auto-login.'
                                  : 'Tip: Bisa juga isi ICAM365_EMAIL & ICAM365_PASSWORD di file .env.',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF8B949E),
                              ),
                            ),
                            if (cloudError != null && cloudError.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                cloudError,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFF85149),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Email & Password'),
                            selected: !useTokenMode,
                            onSelected: (_) =>
                                setState(() => useTokenMode = false),
                          ),
                          ChoiceChip(
                            label: const Text('Token JWT'),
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
                            labelText: 'Email iCam365',
                            hintText: 'nama@example.com',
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
                          maxLines: 3,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'JWT Token Tange365 (eyJ...)',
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
            ),
            ),
            actions: [
              if (isAuthenticated) ...[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext)
                      .pop(const Icam365CloudDialogResult.logout()),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF85149),
                  ),
                  child: const Text('Logout'),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.of(dialogContext)
                      .pop(const Icam365CloudDialogResult.sync()),
                  child: const Text('Sinkronkan'),
                ),
              ],
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  if (useTokenMode) {
                    Navigator.of(dialogContext).pop(
                      Icam365CloudDialogResult.token(
                        tokenController.text.trim(),
                      ),
                    );
                  } else {
                    Navigator.of(dialogContext).pop(
                      Icam365CloudDialogResult.login(
                        email: emailController.text.trim(),
                        password: passwordController.text,
                      ),
                    );
                  }
                },
                child: Text(useTokenMode ? 'Simpan Token' : 'Login & Sinkron'),
              ),
            ],
          );
        },
      );
    },
  );
}

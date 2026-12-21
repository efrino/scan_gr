import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../core/services/api_client.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/pending_scan_service.dart';
import '../../shared/app_colors.dart';
import '../../shared/widgets/result_panel.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  // Field label "Username" di UI, tapi API pakai field "email"
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  bool isLoading = false;
  bool obscure = true;
  String? _errorMsg;

  /// Ditolak server (email/password salah): kolom password diberi garis merah.
  bool _credentialError = false;

  /// Sesi berakhir dari server: jumlah antrian yang tetap aman di HP.
  int? _expiredPending;
  String _version = '';

  @override
  void initState() {
    super.initState();
    if (ApiClient.sessionExpired) {
      ApiClient.sessionExpired = false;
      PendingScanService.count().then((n) {
        if (mounted) setState(() => _expiredPending = n);
      });
    }
    PackageInfo.fromPlatform().then((p) {
      if (mounted) setState(() => _version = 'v${p.version} (${p.buildNumber})');
    });
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void _clearError(String _) {
    if (_errorMsg == null && !_credentialError) return;
    setState(() {
      _errorMsg = null;
      _credentialError = false;
    });
  }

  Future<void> handleLogin() async {
    final email = emailController.text.trim();
    final password = passwordController.text.trim();

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _errorMsg = 'Email dan password wajib diisi.';
        _credentialError = false;
      });
      return;
    }

    setState(() {
      isLoading = true;
      _errorMsg = null;
      _credentialError = false;
    });

    // ── Endpoint: POST /api/login  ────────────────────────────────────────
    // Payload: { email, password }
    // Response: { status, message, token, expired_at, user: { nik_user, ... } }
    final uri = Uri.parse('${ApiConstants.baseUrl}/login');
    debugPrint('[Login] POST → $uri');
    debugPrint('[Login]   email: $email');

    try {
      final response = await ApiClient.postNoAuth(
        uri,
        body: jsonEncode({
          'email': email,
          'password': password,
          // Token per device: login di sini tidak mengeluarkan device lain.
          ...await AppUpdateService.deviceParams(),
        }),
      );

      debugPrint('[Login] ← status: ${response.statusCode}');
      debugPrint('[Login]   raw body: ${response.body}');

      final data = jsonDecode(response.body) as Map<String, dynamic>;

      // ── Cek status login sukses ─────────────────────────────────────────
      final bool isSuccess = data['status'] == true && data['token'] != null;

      if (!isSuccess) {
        final msg =
            data['message']?.toString() ??
            data['error']?.toString() ??
            'Login gagal. Periksa username & password.';
        setState(() {
          isLoading = false;
          _errorMsg = msg;
          _credentialError = true;
        });
        debugPrint('[Login] ✗ gagal: $msg');
        return;
      }

      // ── Ambil token dari root response ──────────────────────────────────
      final token = data['token']?.toString() ?? '';
      debugPrint(
        '[Login] ✓ token: ${token.substring(0, token.length.clamp(0, 16))}...',
      );

      // ── Ambil user info dari data['user'] ───────────────────────────────
      final user = data['user'] is Map<String, dynamic>
          ? data['user'] as Map<String, dynamic>
          : <String, dynamic>{};

      // NIK untuk query API history & scan
      final nik = user['nik_user']?.toString() ?? '';
      // Nama tampil: pic_user > cp_name > email
      final displayName = (user['pic_user']?.toString().isNotEmpty == true)
          ? user['pic_user'].toString()
          : (user['cp_name']?.toString().isNotEmpty == true)
          ? user['cp_name'].toString()
          : email;
      final userEmail = user['email']?.toString() ?? email;
      final companyName =
          user['company_name']?.toString() ?? user['cp_name']?.toString() ?? '';
      final role = user['role']?.toString() ?? 'user';

      debugPrint('[Login] ✓ nik=$nik | name=$displayName | email=$userEmail');

      // ── Simpan ke SharedPreferences ─────────────────────────────────────
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('token', token);
      await prefs.setString('role', role);
      await prefs.setString('username', displayName);
      await prefs.setString('email', userEmail);
      await prefs.setString('company', companyName);
      await prefs.setString('nik', nik);

      debugPrint('[Login] ✓ sesi tersimpan (nik=$nik) → navigasi ke /home');
      NotificationService.registerToken(); // tidak ditunggu

      setState(() => isLoading = false);

      if (mounted) {
        Navigator.pushReplacementNamed(context, '/home');
      }
    } on ApiResponseException catch (e) {
      debugPrint('[Login] ✗ Server return non-JSON HTTP ${e.statusCode}');
      setState(() {
        isLoading = false;
        _errorMsg = 'Server error (HTTP ${e.statusCode}). Coba lagi.';
      });
    } on SocketException catch (e) {
      debugPrint('[Login] ✗ SocketException: $e');
      setState(() {
        isLoading = false;
        _errorMsg =
            'Tidak dapat terhubung ke server. Periksa koneksi internet.';
      });
    } on http.ClientException catch (e) {
      debugPrint('[Login] ✗ ClientException: $e');
      setState(() {
        isLoading = false;
        _errorMsg = 'Koneksi bermasalah: ${e.message}';
      });
    } catch (e) {
      debugPrint('[Login] ✗ Error: $e');
      setState(() {
        isLoading = false;
        _errorMsg = 'Terjadi kesalahan: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 280 + top,
                    padding: EdgeInsets.only(top: top),
                    decoration: const BoxDecoration(
                      color: AppColors.navy,
                      borderRadius: BorderRadius.vertical(
                        bottom: Radius.circular(28),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Image.asset(
                            'assets/images/ico.png',
                            semanticLabel: 'Logo New Armada',
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'GR Scanner',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'PT Mekar Armada Jaya',
                          style: TextStyle(
                            color: AppColors.onNavyMuted,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
                    child: AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Masuk ke akun Anda',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_expiredPending != null) ...[
                            const SizedBox(height: 18),
                            _SessionNotice(pending: _expiredPending!),
                          ],
                          const SizedBox(height: 18),
                          const _FieldLabel('Email'),
                          TextField(
                            controller: emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            onChanged: _clearError,
                            style: const TextStyle(fontSize: 16),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.mail_outline_rounded),
                            ),
                          ),
                          const SizedBox(height: 18),
                          const _FieldLabel('Password'),
                          TextField(
                            controller: passwordController,
                            obscureText: obscure,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            onChanged: _clearError,
                            onSubmitted: (_) => handleLogin(),
                            style: const TextStyle(fontSize: 16),
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.lock_outline_rounded),
                              suffixIcon: IconButton(
                                tooltip: obscure
                                    ? 'Tampilkan password'
                                    : 'Sembunyikan password',
                                icon: Icon(
                                  obscure
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                                onPressed: () =>
                                    setState(() => obscure = !obscure),
                              ),
                              enabledBorder: _credentialError
                                  ? const OutlineInputBorder(
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(12),
                                      ),
                                      borderSide: BorderSide(
                                        color: AppColors.danger,
                                        width: 1.5,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                          if (_errorMsg != null) ...[
                            const SizedBox(height: 8),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: AppColors.danger,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMsg!,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: AppColors.danger,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: isLoading ? null : handleLogin,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.navy,
                            ),
                            child: isLoading
                                ? const SizedBox.square(
                                    dimension: 24,
                                    child: CircularProgressIndicator(
                                      color: AppColors.navy,
                                      strokeWidth: 3,
                                    ),
                                  )
                                : const Text('Masuk'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                    child: Text(
                      [
                        '© 2026 PT Mekar Armada Jaya',
                        if (_version.isNotEmpty) _version,
                      ].join(' · '),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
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

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: AppColors.textStrong,
        ),
      ),
    );
  }
}

class _SessionNotice extends StatelessWidget {
  final int pending;
  const _SessionNotice({required this.pending});

  @override
  Widget build(BuildContext context) {
    return NoteBox(
      warning: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.schedule_rounded, color: AppColors.warning, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'Sesi berakhir, silakan login lagi.',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (pending > 0)
                    TextSpan(
                      text:
                          ' $pending scan tersimpan di HP dan akan dikirim setelah login.',
                    ),
                ],
              ),
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

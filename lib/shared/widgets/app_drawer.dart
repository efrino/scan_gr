import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import '../../core/services/api_client.dart';
import '../../core/services/pending_scan_service.dart';
import '../app_colors.dart';
import '../app_theme.dart';
import '../format.dart';
import 'result_panel.dart';

class AppDrawer extends StatefulWidget {
  const AppDrawer({super.key});

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> {
  String _username = 'User';
  String _email = '';
  String _nik = '';
  String _version = '';

  @override
  void initState() {
    super.initState();
    _loadUser();
  }

  Future<void> _loadUser() async {
    final prefs = await SharedPreferences.getInstance();
    final pkg = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() {
      _username = prefs.getString('username') ?? 'User';
      _email = prefs.getString('email') ?? '';
      _nik = prefs.getString('nik') ?? '';
      _version = 'v${pkg.version} (${pkg.buildNumber})';
    });
  }

  Future<void> _handleLogout(BuildContext context) async {
    final pending = await PendingScanService.count();
    if (!context.mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => _LogoutDialog(pending: pending),
    );
    if (confirm != true) return;

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');

    if (token != null && token.isNotEmpty) {
      try {
        debugPrint('[Drawer] POST logout → ${ApiConstants.baseUrl}/logout');
        await ApiClient.post(Uri.parse('${ApiConstants.baseUrl}/logout'));
        debugPrint('[Drawer] ✓ logout berhasil di server');
      } catch (e) {
        // Abaikan error jaringan saat logout, tetap bersihkan sesi lokal
        debugPrint('[Drawer] ✗ Logout API Error (sesi lokal tetap dihapus): $e');
      }
    }

    // Antrean offline sengaja tidak dihapus: dikirim setelah login lagi.
    await prefs.remove('token');
    await prefs.remove('role');
    await prefs.remove('username');
    await prefs.remove('email');
    await prefs.remove('company');
    await prefs.remove('nik'); // ← penting: hapus juga NIK

    debugPrint('[Drawer] sesi lokal dihapus → redirect ke /login');

    if (context.mounted) {
      Navigator.pushReplacementNamed(context, '/login'); // clear stack
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentRoute = ModalRoute.of(context)?.settings.name;
    final padding = MediaQuery.paddingOf(context);

    return Drawer(
      width: 304,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: AppColors.navy,
            padding: EdgeInsets.fromLTRB(20, 22 + padding.top, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Image.asset('assets/images/ico.png'),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'GR Scanner',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: AppColors.navyRaised,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        initials(_username),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _username,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_email.isNotEmpty)
                            Text(
                              _email,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.onNavyMuted,
                                fontSize: 13,
                              ),
                            ),
                          if (_nik.isNotEmpty)
                            Text(
                              'NIK $_nik',
                              style: const TextStyle(
                                color: AppColors.onNavyMuted,
                                fontFamily: AppColors.mono,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _MenuItem(
                  icon: Icons.home_outlined,
                  title: 'Beranda',
                  route: '/home',
                  currentRoute: currentRoute,
                ),
                _MenuItem(
                  icon: Icons.local_shipping_outlined,
                  title: 'Riwayat Kedatangan',
                  route: '/history',
                  currentRoute: currentRoute,
                ),
                _MenuItem(
                  icon: Icons.link_rounded,
                  title: 'Riwayat Pengawinan',
                  route: '/pair-history',
                  currentRoute: currentRoute,
                ),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: _Tile(
              icon: Icons.logout_rounded,
              title: 'Keluar',
              onTap: () => _handleLogout(context),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(26, 0, 26, 16 + padding.bottom),
            child: Text(
              'GR Scanner $_version',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String route;
  final String? currentRoute;

  const _MenuItem({
    required this.icon,
    required this.title,
    required this.route,
    this.currentRoute,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = currentRoute == route;
    return _Tile(
      icon: icon,
      title: title,
      selected: isSelected,
      onTap: () {
        Navigator.pop(context); // close drawer
        if (isSelected) return;
        // Selalu satu Beranda di dasar tumpukan; halaman lain di atasnya.
        // pushReplacement dulu menumpuk Beranda ganda dan halaman scan lama.
        final nav = Navigator.of(context);
        if (route == '/home') {
          nav.pushNamedAndRemoveUntil('/home', (_) => false);
        } else {
          nav.pushNamedAndRemoveUntil(route, ModalRoute.withName('/home'));
        }
      },
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  const _Tile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.action : AppColors.textStrong;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? AppColors.actionTint : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(icon, color: color, size: 22),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        color: color,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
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

class _LogoutDialog extends StatelessWidget {
  final int pending;
  const _LogoutDialog({required this.pending});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Keluar dari akun?',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            const Text(
              'Anda perlu login lagi sebelum bisa scan.',
              style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
            ),
            if (pending > 0) ...[
              const SizedBox(height: 14),
              NoteBox(
                warning: true,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$pending scan belum terkirim',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const TextSpan(
                        text:
                            ' tetap tersimpan di HP dan dikirim setelah Anda login lagi.',
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Batal'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.navy,
                      minimumSize: const Size.fromHeight(52),
                      textStyle: const TextStyle(
                        fontFamily: appFont,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Keluar'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

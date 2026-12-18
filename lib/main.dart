import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'core/services/api_client.dart';
import 'core/services/notification_service.dart';
import 'features/splash/splash_screen.dart';
import 'features/auth/login_page.dart';
import 'features/home/home_page.dart';
import 'features/pairing/pair_history_page.dart';
import 'features/pairing/pair_page.dart';
import 'features/scan/scan_page.dart';
import 'features/history/history_page.dart';
import 'features/update/update_gate.dart';

void main() {
  // Log memuat token & data user, jadi dimatikan di build release.
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  WidgetsFlutterBinding.ensureInitialized();
  // Tidak ditunggu: app tampil dulu, push siap menyusul.
  NotificationService.init();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Mekar Armada Jaya',
      navigatorKey: ApiClient.navigatorKey, // ← wajib agar redirect 401 bekerja
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      // Cek versi & ajakan update di atas semua halaman.
      builder: (context, child) =>
          UpdateGate(child: child!),
      initialRoute: '/',
      routes: {
        '/': (context) => const SplashScreen(),
        '/login': (context) => const LoginPage(),
        '/home': (context) => const HomePage(),
        '/scan': (context) => const ScanPage(),
        '/history': (context) => const HistoryPage(),
        '/pair': (context) => const PairPage(),
        '/pair-history': (context) => const PairHistoryPage(),
      },
    );
  }
}

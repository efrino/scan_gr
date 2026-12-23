import 'package:flutter/widgets.dart';

/// Memberi tahu halaman kamera saat tertutup halaman lain atau kembali di depan,
/// supaya kamera hanya menyala di halaman yang sedang tampil. PageRoute saja:
/// dialog di atas halaman scan tidak dihitung.
final appRouteObserver = RouteObserver<PageRoute<void>>();

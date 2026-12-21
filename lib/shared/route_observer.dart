import 'package:flutter/widgets.dart';

/// Memberi tahu halaman kamera saat tertutup halaman lain atau kembali di depan,
/// supaya kamera hanya menyala di halaman yang sedang tampil.
final appRouteObserver = RouteObserver<ModalRoute<void>>();

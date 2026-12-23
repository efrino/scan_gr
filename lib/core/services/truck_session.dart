import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Penulisan nopol yang seragam, supaya satu truck selalu satu kelompok.
class Nopol {
  Nopol._();

  static final _plate = RegExp(r'^([A-Z]{1,2})(\d{1,4})([A-Z]{0,3})$');

  static String _strip(String raw) =>
      raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  /// `b1234xyz` → `B 1234 XYZ`. Pelat khusus (mis. TNI) hanya dirapikan.
  static String format(String raw) {
    final s = _strip(raw);
    final m = _plate.firstMatch(s);
    if (m == null) return s;
    return [
      for (var i = 1; i <= 3; i++)
        if (m[i]!.isNotEmpty) m[i]!,
    ].join(' ');
  }

  /// Longgar dengan sengaja: pelat yang tidak biasa tidak boleh menahan scan.
  static bool isValid(String raw) {
    final s = _strip(raw);
    return s.length >= 4 && s.length <= 10 && s.contains(RegExp(r'\d'));
  }
}

/// Truck yang barangnya sedang discan. Disimpan di HP sampai operator menekan
/// "Selesai", jadi tetap ada walau aplikasi ditutup.
class TruckSession {
  static const _key = 'truck_session';

  @visibleForTesting
  static Duration remindEvery = const Duration(minutes: 30);

  final String nik;
  final String nopol;
  final DateTime startedAt;

  /// Terakhir kali operator memastikan masih di truck ini.
  final DateTime confirmedAt;

  /// Label box yang discan dari truck ini.
  final Set<String> barcodes;

  const TruckSession._({
    required this.nik,
    required this.nopol,
    required this.startedAt,
    required this.confirmedAt,
    required this.barcodes,
  });

  TruckSession.start({
    required this.nik,
    required String nopol,
    required DateTime now,
  }) : nopol = Nopol.format(nopol),
       startedAt = now,
       confirmedAt = now,
       barcodes = const {};

  int get count => barcodes.length;
  DateTime get remindAt => confirmedAt.add(remindEvery);

  TruckSession confirm(DateTime now) => _copy(confirmedAt: now);
  TruckSession withBarcode(String barcode) =>
      _copy(barcodes: {...barcodes, barcode});

  TruckSession _copy({DateTime? confirmedAt, Set<String>? barcodes}) =>
      TruckSession._(
        nik: nik,
        nopol: nopol,
        startedAt: startedAt,
        confirmedAt: confirmedAt ?? this.confirmedAt,
        barcodes: barcodes ?? this.barcodes,
      );

  /// Null bila tidak ada, rusak, atau milik akun lain.
  static Future<TruckSession?> load(String nik) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['nik'] != nik) return null;
      return TruckSession._(
        nik: nik,
        nopol: j['nopol'] as String,
        startedAt: DateTime.parse(j['started_at'] as String),
        confirmedAt: DateTime.parse(j['confirmed_at'] as String),
        barcodes: {...(j['barcodes'] as List).cast<String>()},
      );
    } catch (e) {
      debugPrint('[TruckSession] data rusak, diabaikan: $e');
      return null;
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'nik': nik,
        'nopol': nopol,
        'started_at': startedAt.toIso8601String(),
        'confirmed_at': confirmedAt.toIso8601String(),
        'barcodes': barcodes.toList(),
      }),
    );
  }

  static Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(_key);
}

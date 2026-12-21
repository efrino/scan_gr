import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scan_gr/core/services/api_client.dart';
import 'package:scan_gr/core/services/pending_scan_service.dart';
import 'package:scan_gr/features/scan/scan_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const id = 'M014516074867261201000100-001';
const id2 = 'M014516074867261201000100-002';

Map<String, dynamic> labelbox(String code, {bool scanned = false}) => {
  'id_box_label': code,
  'material': 'MMK403049',
  'quantity': '100',
  'is_scanned': scanned ? 'Y' : 'N',
};

http.Response json(Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), 200);

void main() {
  late void Function(String) scan;
  late DateTime now;
  late List<http.Request> calls;

  /// [reply] menjawab tiap request menurut path-nya.
  Future<void> open(
    WidgetTester tester,
    http.Response Function(http.Request req) reply,
  ) async {
    calls = [];
    now = DateTime(2026, 12, 21, 9);
    ApiClient.client = MockClient((req) async {
      calls.add(req);
      return reply(req);
    });
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ScanPage(
          clock: () => now,
          cameraBuilder: (onCodes) {
            scan = (code) => onCodes([code]);
            return const ColoredBox(color: Colors.black);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> scanCode(WidgetTester tester, String code) async {
    scan(code);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  void away(int ms) => now = now.add(Duration(milliseconds: ms));

  int posts() => calls.where((c) => c.method == 'POST').length;

  /// Label belum discan, POST berhasil.
  http.Response okServer(http.Request req) =>
      req.url.path.endsWith('get-labelbox')
      ? json({
          'status': true,
          'data': labelbox(req.url.queryParameters['barcode']!),
        })
      : json({'success': true, 'message': 'GR berhasil diproses'});

  setUp(() {
    SharedPreferences.setMockInitialValues({'token': 'abc', 'nik': 'M.9671'});
    ApiClient.resetFallbackState();
  });

  testWidgets('berhasil: hasil tampil, kamera langsung siap tanpa tombol', (
    t,
  ) async {
    await open(t, okServer);
    await scanCode(t, id);
    expect(find.text('Berhasil discan'), findsOneWidget);
    expect(find.text('MMK403049'), findsOneWidget);
    expect(find.text('Scan ulang'), findsNothing);
    expect(posts(), 1);

    // Label berikutnya langsung diproses.
    away(300);
    await scanCode(t, id2);
    expect(find.text('Berhasil discan'), findsOneWidget);
    expect(find.text(id2), findsOneWidget);
    expect(posts(), 2);
  });

  testWidgets('label yang masih di depan kamera tidak dikirim ulang', (
    t,
  ) async {
    await open(t, okServer);
    await scanCode(t, id);
    for (var i = 0; i < 10; i++) {
      away(250);
      await scanCode(t, id);
    }
    expect(posts(), 1);

    // Dijauhkan lalu diarahkan lagi: dicek ke server lagi.
    away(5000);
    await scanCode(t, id);
    expect(calls.where((c) => c.method == 'GET'), hasLength(2));
  });

  testWidgets('gagal: kamera berhenti sampai Scan ulang ditekan', (t) async {
    await open(
      t,
      (_) => json({'status': false, 'message': 'Label box tidak terdaftar'}),
    );
    await scanCode(t, id);
    expect(find.text('Tidak ditemukan'), findsOneWidget);
    expect(find.text('Kamera berhenti'), findsOneWidget);

    away(3000);
    await scanCode(t, id2);
    expect(calls, hasLength(1), reason: 'kamera berhenti setelah gagal');

    await t.tap(find.text('Scan ulang'));
    await t.pumpAndSettle();
    expect(find.text('Tidak ditemukan'), findsNothing);

    // Label yang sama boleh langsung dicoba lagi walau belum dijauhkan.
    away(100);
    await scanCode(t, id);
    expect(calls, hasLength(2));
  });

  testWidgets('sudah discan: oranye, tidak dikirim ke SAP', (t) async {
    await open(t, (_) => json({'status': true, 'data': labelbox(id, scanned: true)}));
    await scanCode(t, id);
    expect(find.text('Sudah discan'), findsOneWidget);
    expect(find.text('Scan ulang'), findsNothing);
    expect(posts(), 0);
  });

  testWidgets('offline: tersimpan di HP, masuk antrean', (t) async {
    await open(t, (_) => throw const SocketException('down'));
    await scanCode(t, id);
    expect(find.text('Tersimpan di HP'), findsOneWidget);
    expect(find.text('Scan ulang'), findsNothing);
    expect(await PendingScanService.contains(id), isTrue);
  });

  testWidgets('server lambat: tersimpan dulu, lalu berhasil saat terkirim', (
    t,
  ) async {
    await open(t, (req) {
      if (req.url.path.endsWith('get-labelbox')) return okServer(req);
      throw StateError('dijawab lewat delayed di bawah');
    });
    ApiClient.client = MockClient((req) async {
      calls.add(req);
      if (req.method == 'GET') return okServer(req);
      await Future.delayed(const Duration(seconds: 15));
      return okServer(req);
    });
    scan(id);
    await t.pump(const Duration(seconds: 13));
    await t.pump();
    expect(find.text('Tersimpan di HP'), findsOneWidget);
    expect(await PendingScanService.contains(id), isTrue);

    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('Berhasil discan'), findsOneWidget);
    expect(await PendingScanService.contains(id), isFalse);
  });

  testWidgets('TAG FIFO discan di sini: petunjuk saja, tanpa ke server', (
    t,
  ) async {
    await open(t, okServer);
    scan('TAG:$id');
    await t.pump();
    expect(find.text('Ini TAG FIFO'), findsOneWidget);
    expect(calls, isEmpty);
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(find.text('Ini TAG FIFO'), findsNothing);
  });
}

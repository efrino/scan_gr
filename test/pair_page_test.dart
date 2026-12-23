import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scan_gr/core/services/api_client.dart';
import 'package:scan_gr/features/pairing/pair_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const id = 'M014516074867261201000100-001';
const tag = 'TAG:$id';
const otherId = 'M014516074867261201000100-002';

Map<String, dynamic> label({bool paired = false, String by = 'M.9671'}) => {
  'id_box_label': id,
  'material': 'MMK403049',
  'job_no': 'TDF14SF',
  'quantity': 100,
  'lokasi': 'RAK A-03',
  if (paired) 'paired_by': by,
  if (paired) 'paired_name': 'IBNU',
  if (paired) 'paired_at': '2026-12-17 15:20:00',
};

http.Response reply(int status, String code, [Map<String, dynamic>? data]) =>
    http.Response(
      jsonEncode({
        'status': status == 200,
        'code': code,
        'message': 'pesan server',
        'data': ?data,
      }),
      status,
    );

void main() {
  late void Function(String) scan;
  late void Function(List<String>) scanMany;
  late DateTime now;
  late List<http.Request> calls;

  /// Jawaban server berurutan, satu per request.
  Future<void> open(
    WidgetTester tester,
    List<http.Response Function()> replies,
  ) async {
    calls = [];
    now = DateTime(2026, 12, 18, 9);
    ApiClient.client = MockClient((req) async {
      calls.add(req);
      return replies[calls.length - 1]();
    });
    tester.view.physicalSize = const Size(720, 1510);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        routes: {'/scan': (_) => const Text('HALAMAN KEDATANGAN')},
        home: PairPage(
          clock: () => now,
          cameraBuilder: (onCodes) {
            scanMany = onCodes;
            scan = (code) => onCodes([code]);
            return const ColoredBox(color: Colors.black);
          },
        ),
      ),
    );
  }

  Future<void> scanCode(WidgetTester tester, String code) async {
    scan(code);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  void away(int ms) => now = now.add(Duration(milliseconds: ms));

  setUp(() {
    SharedPreferences.setMockInitialValues({'token': 'abc', 'nik': 'M.9671'});
    ApiClient.resetFallbackState();
  });

  testWidgets('label box lalu TAG: kawin dan kembali ke langkah 1', (t) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(200, 'PAIRED', label(paired: true)),
    ]);
    await scanCode(t, id);
    expect(find.text('Sekarang scan QR di TAG FIFO'), findsOneWidget);
    expect(find.text('MMK403049'), findsOneWidget);

    scan(tag);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Berhasil dicocokkan'), findsOneWidget);
    expect(find.text('RAK A-03'), findsOneWidget);
    expect(jsonDecode(calls.last.body), {'labelbox': id, 'tag': tag});

    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('Scan barcode label box'), findsOneWidget);
    expect(find.text('1 label box selesai dicocokkan'), findsOneWidget);
  });

  testWidgets('label box terbaca: tanda besar sekilas, tidak menahan TAG', (
    t,
  ) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(200, 'READY', label()),
      () => reply(200, 'PAIRED', label(paired: true)),
    ]);
    await scanCode(t, id);
    expect(find.text('Label box terscan'), findsOneWidget);
    expect(find.text('MMK403049 · 100 pcs'), findsOneWidget);

    // Label box yang masih di depan kamera tidak dianggap salah scan.
    away(250);
    scan(id);
    await t.pump();
    expect(find.textContaining('Ini bukan TAG FIFO'), findsNothing);

    await t.pump(const Duration(milliseconds: 1500));
    await t.pumpAndSettle();
    expect(find.text('Label box terscan'), findsNothing);
    expect(find.text('Sekarang scan QR di TAG FIFO'), findsOneWidget);

    await t.tap(find.text('Ganti'));
    await t.pumpAndSettle();
    away(5000);
    await scanCode(t, id);
    expect(find.text('Label box terscan'), findsOneWidget);
    await scanCode(t, tag);
    expect(jsonDecode(calls.last.body), {'labelbox': id, 'tag': tag});
  });

  testWidgets('label box tidak pernah dianggap TAG, walau discan berulang', (
    t,
  ) async {
    await open(t, [() => reply(200, 'READY', label())]);
    await scanCode(t, id);
    await t.pump(const Duration(seconds: 2)); // tanda "terscan" hilang
    for (final ms in [250, 250, 5000, 60000]) {
      away(ms);
      scan(id);
      await t.pump();
      expect(find.textContaining('Ini bukan TAG FIFO'), findsOneWidget);
    }
    expect(calls, hasLength(1));
    await t.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('TAG discan duluan: diminta scan label box, tanpa ke server', (
    t,
  ) async {
    await open(t, []);
    scan(tag);
    await t.pump();
    expect(find.textContaining('Ini TAG FIFO'), findsOneWidget);
    expect(calls, isEmpty);
    await t.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('lembar ditutup, TAG salah masih di kamera: tidak diulang', (
    t,
  ) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(422, 'MISMATCH'),
    ]);
    await scanCode(t, id);
    await scanCode(t, 'TAG:$otherId');
    for (var i = 0; i < 10; i++) {
      away(250);
      scan('TAG:$otherId');
    }
    await t.tap(find.text('Scan TAG lagi'));
    await t.pumpAndSettle();
    away(250);
    scan('TAG:$otherId');
    await t.pump();
    expect(calls, hasLength(2));
    expect(find.textContaining('Baru saja discan'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('TAG salah: label box tetap, TAG bisa discan lagi', (t) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(422, 'MISMATCH'),
    ]);
    await scanCode(t, id);
    await scanCode(t, 'TAG:$otherId');
    expect(find.text('TAG FIFO tidak cocok'), findsOneWidget);
    expect(find.text(otherId), findsOneWidget);

    await t.tap(find.text('Scan TAG lagi'));
    await t.pumpAndSettle();
    expect(find.text('Sekarang scan QR di TAG FIFO'), findsOneWidget);
    expect(find.text('MMK403049'), findsOneWidget);
  });

  testWidgets('belum scan kedatangan: diarahkan ke menunya', (t) async {
    await open(t, [() => reply(422, 'NOT_SCANNED', label())]);
    await scanCode(t, id);
    expect(find.text('Belum scan kedatangan'), findsOneWidget);
    await t.tap(find.text('Buka Scan Kedatangan'));
    await t.pumpAndSettle();
    expect(find.text('HALAMAN KEDATANGAN'), findsOneWidget);
  });

  testWidgets('koneksi putus saat kawin: coba lagi, sudah tercatat = sukses', (
    t,
  ) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => throw const SocketException('down'), // server utama
      () => throw const SocketException('down'), // server lokal
      () => reply(409, 'ALREADY_PAIRED', label(paired: true)),
    ]);
    await scanCode(t, id);
    await scanCode(t, tag);
    expect(find.text('Tidak ada koneksi'), findsOneWidget);

    await t.tap(find.text('Coba lagi'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Berhasil dicocokkan'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
  });

  testWidgets('sudah dicocokkan orang lain bukan dianggap sukses', (t) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(409, 'ALREADY_PAIRED', label(paired: true, by: 'G.9224')),
    ]);
    await scanCode(t, id);
    await scanCode(t, tag);
    expect(find.text('Sudah dicocokkan'), findsOneWidget);
    expect(find.text('Berhasil dicocokkan'), findsNothing);
  });

  testWidgets('label box dan TAG terlihat bersamaan: dipakai yang ditunggu', (
    t,
  ) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(422, 'MISMATCH'),
    ]);
    scanMany([tag, id]);
    await t.pumpAndSettle(const Duration(milliseconds: 50));
    expect(jsonDecode(calls.last.body), {'labelbox': id});
    scanMany([id, tag]);
    await t.pumpAndSettle(const Duration(milliseconds: 50));
    expect(jsonDecode(calls.last.body), {'labelbox': id, 'tag': tag});
  });

  testWidgets('lembar sukses ditutup tepat sebelum waktunya: halaman tetap', (
    t,
  ) async {
    await open(t, [
      () => reply(200, 'READY', label()),
      () => reply(200, 'PAIRED', label(paired: true)),
    ]);
    await scanCode(t, id);
    scan(tag);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 2450));
    await t.tap(find.text('Cocokkan label box berikutnya'));
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Scan barcode label box'), findsOneWidget);
  });

  testWidgets('API belum ada di server: pesan jelas', (t) async {
    await open(t, [() => http.Response('<h1>404</h1>', 404)]);
    await scanCode(t, id);
    expect(find.text('Fitur belum aktif'), findsOneWidget);
  });
}

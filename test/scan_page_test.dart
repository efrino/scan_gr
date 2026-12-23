import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scan_gr/core/services/api_client.dart';
import 'package:scan_gr/core/services/pending_scan_service.dart';
import 'package:scan_gr/core/services/truck_session.dart';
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

  /// Mulai truck baru dari halaman isi nopol.
  Future<void> startTruck(
    WidgetTester tester, [
    String nopol = 'b1234xyz',
  ]) async {
    await tester.enterText(find.byType(TextField), nopol);
    await tester.tap(find.text('Mulai scan'));
    await tester.pumpAndSettle();
  }

  /// [reply] menjawab tiap request menurut path-nya. [nopol] false: berhenti
  /// di halaman pertama yang tampil.
  Future<void> open(
    WidgetTester tester,
    http.Response Function(http.Request req) reply, {
    bool nopol = true,
  }) async {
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
          key: UniqueKey(),
          clock: () => now,
          cameraBuilder: (onCodes) {
            scan = (code) => onCodes([code]);
            return const ColoredBox(key: Key('kamera'), color: Colors.black);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (nopol) await startTruck(tester);
  }

  Future<void> scanCode(WidgetTester tester, String code) async {
    scan(code);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  void away(int ms) => now = now.add(Duration(milliseconds: ms));

  int posts() => calls.where((c) => c.method == 'POST').length;
  Map<String, dynamic> lastPost() =>
      jsonDecode(calls.lastWhere((c) => c.method == 'POST').body)
          as Map<String, dynamic>;

  /// Majukan jam dan timer bersamaan.
  Future<void> wait(WidgetTester tester, Duration d) async {
    now = now.add(d);
    await tester.pump(d);
    await tester.pumpAndSettle();
  }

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
    PendingScanService.lastSent.value = null;
  });

  group('nopol truck', () {
    testWidgets('belum diisi: kamera tidak terbuka', (t) async {
      await open(t, okServer, nopol: false);
      expect(find.text('Masukkan nopol truck'), findsOneWidget);
      expect(find.byKey(const Key('kamera')), findsNothing);

      await t.enterText(find.byType(TextField), 'B');
      await t.tap(find.text('Mulai scan'));
      await t.pumpAndSettle();
      expect(find.textContaining('Nopol belum lengkap'), findsOneWidget);
      expect(find.byKey(const Key('kamera')), findsNothing);
    });

    testWidgets('belum lengkap lewat Enter: keyboard tetap terbuka', (t) async {
      await open(t, okServer, nopol: false);
      await t.enterText(find.byType(TextField), 'B1');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.textContaining('Nopol belum lengkap'), findsOneWidget);
      expect(t.testTextInput.isVisible, isTrue);

      await t.enterText(find.byType(TextField), 'B1234XYZ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('kamera')), findsOneWidget);
      expect(t.testTextInput.isVisible, isFalse);
    });

    testWidgets('dirapikan, tampil di atas, ikut terkirim tiap scan', (
      t,
    ) async {
      await open(t, okServer, nopol: false);
      await t.enterText(find.byType(TextField), 'b1234xyz');
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'B 1234 XYZ',
      );
      await t.tap(find.text('Mulai scan'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('kamera')), findsOneWidget);
      expect(find.text('B 1234 XYZ'), findsOneWidget);

      await scanCode(t, id);
      expect(lastPost(), {
        'barcode': id,
        'nik': 'M.9671',
        'qty': '100',
        'nopol': 'B 1234 XYZ',
      });
      away(300);
      await scanCode(t, id2);
      expect(lastPost()['nopol'], 'B 1234 XYZ');
      expect(find.textContaining('2 label box · mulai'), findsOneWidget);
    });

    testWidgets('Selesai: dikonfirmasi dulu, lalu nopol dihapus', (t) async {
      await open(t, okServer);
      await scanCode(t, id);
      await t.tap(find.text('Selesai'));
      await t.pumpAndSettle();
      expect(find.text('Truck ini sudah selesai?'), findsOneWidget);

      // Selama ditanya, label yang terlihat kamera tidak diproses.
      away(3000);
      await scanCode(t, id2);
      expect(posts(), 1);

      await t.tap(find.text('Belum, lanjut scan'));
      await t.pumpAndSettle();
      away(3000);
      await scanCode(t, id2);
      expect(posts(), 2);

      await t.tap(find.text('Selesai'));
      await t.pumpAndSettle();
      await t.tap(find.text('Ya, selesai'));
      await t.pumpAndSettle();
      expect(find.text('Nopol truck berikutnya'), findsOneWidget);
      expect(
        find.text('Truck B 1234 XYZ selesai, 2 label box discan.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('kamera')), findsNothing);
      expect(await TruckSession.load('M.9671'), isNull);

      await startTruck(t, 'D 99 AB');
      away(3000);
      await scanCode(t, 'M014516074867261201000100-003');
      expect(lastPost()['nopol'], 'D 99 AB');
    });

    testWidgets('tiap 30 menit ditanya, scan berhenti sampai dijawab', (
      t,
    ) async {
      await open(t, okServer);
      await wait(t, const Duration(minutes: 29));
      expect(find.text('Masih di truck ini?'), findsNothing);
      await wait(t, const Duration(minutes: 1));
      expect(find.text('Masih di truck ini?'), findsOneWidget);
      await scanCode(t, id);
      expect(calls, isEmpty);

      await t.tap(find.text('Ya, masih truck ini'));
      await t.pumpAndSettle();
      away(2000);
      await scanCode(t, id);
      expect(posts(), 1);

      await wait(t, const Duration(minutes: 30));
      expect(find.text('Masih di truck ini?'), findsOneWidget);
      await t.tap(find.text('Sudah ganti truck'));
      await t.pumpAndSettle();
      expect(find.text('Nopol truck berikutnya'), findsOneWidget);
    });

    testWidgets('waktunya tiba saat menunggu server: ditanya sesudahnya', (
      t,
    ) async {
      await open(t, okServer);
      ApiClient.client = MockClient((req) async {
        calls.add(req);
        if (req.method == 'POST') {
          await Future.delayed(const Duration(seconds: 8));
        }
        return okServer(req);
      });
      now = now.add(const Duration(minutes: 29, seconds: 58));
      await t.pump(const Duration(minutes: 29, seconds: 58));
      scan(id);
      now = now.add(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 5));
      expect(find.text('Masih di truck ini?'), findsNothing);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(find.text('Berhasil discan'), findsOneWidget);
      expect(find.text('Masih di truck ini?'), findsOneWidget);
    });

    testWidgets('halaman dibuka lagi: truck yang sama, kecuali ganti akun', (
      t,
    ) async {
      await open(t, okServer);
      await scanCode(t, id);
      await open(t, okServer, nopol: false);
      expect(find.text('B 1234 XYZ'), findsOneWidget);
      expect(find.textContaining('1 label box · mulai'), findsOneWidget);

      (await SharedPreferences.getInstance()).setString('nik', 'G.9224');
      await open(t, okServer, nopol: false);
      expect(find.text('Masukkan nopol truck'), findsOneWidget);
    });

    testWidgets('antrean offline dikirim dengan nopol truck-nya', (t) async {
      var online = false;
      http.Response server(http.Request req) {
        if (!online && req.method == 'POST') {
          throw const SocketException('down');
        }
        if (req.method == 'POST') return okServer(req);
        return json({
          'status': true,
          // Kolom nopol di server masih kosong sebelum discan.
          'data': {
            ...labelbox(req.url.queryParameters['barcode']!),
            'nopol': null,
          },
        });
      }

      await open(t, server);
      await scanCode(t, id);
      expect(find.text('Tersimpan di HP'), findsOneWidget);
      expect(find.textContaining('1 label box · mulai'), findsOneWidget);

      await t.tap(find.text('Selesai'));
      await t.pumpAndSettle();
      expect(find.textContaining('1 scan belum terkirim'), findsOneWidget);
      await t.tap(find.text('Ya, selesai'));
      await t.pumpAndSettle();
      await startTruck(t, 'D 99 AB');

      online = true;
      await PendingScanService.syncAll();
      expect(lastPost()['nopol'], 'B 1234 XYZ');
      await t.pumpAndSettle();
    });
  });

  test('penulisan nopol seragam', () {
    for (final raw in ['b1234xyz', 'B 1234 XYZ', 'b-1234-xyz', ' B1234 xyz ']) {
      expect(Nopol.format(raw), 'B 1234 XYZ');
    }
    expect(Nopol.format('ad8k'), 'AD 8 K');
    expect(Nopol.format('1234-05'), '123405');
    expect(Nopol.isValid('B 1'), isFalse);
    expect(Nopol.isValid('ABCDE'), isFalse);
    expect(Nopol.isValid('1234-05'), isTrue);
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
    await open(
      t,
      (_) => json({'status': true, 'data': labelbox(id, scanned: true)}),
    );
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

  for (final balasan in ['Label box sudah discan', 'error']) {
    testWidgets('jawaban server hilang, dibalas "$balasan": tetap berhasil', (
      t,
    ) async {
      var tercatat = false;
      await open(t, (req) {
        if (req.method == 'GET') {
          return json({'status': true, 'data': labelbox(id, scanned: tercatat)});
        }
        if (tercatat) return json({'status': false, 'message': balasan});
        tercatat = true;
        throw http.ClientException(
          'Connection closed before full header was received',
        );
      });
      await scanCode(t, id);
      expect(find.text('Tersimpan di HP'), findsOneWidget);
      expect(find.textContaining('1 label box · mulai'), findsOneWidget);
      expect(posts(), 1);

      await PendingScanService.syncAll();
      await t.pumpAndSettle();
      expect(find.text('Berhasil discan'), findsOneWidget);
      expect(await PendingScanService.count(), 0);
    });
  }

  for (final method in ['GET', 'POST']) {
    testWidgets('sesi habis saat $method: scan tidak hilang', (t) async {
      addTearDown(() => ApiClient.sessionExpired = false);
      await open(
        t,
        (req) => req.method == method
            ? http.Response('{"status":false}', 401)
            : okServer(req),
      );
      await scanCode(t, id);
      final antrean = (await PendingScanService.getAll()).single;
      expect(antrean['barcode'], id);
      expect(antrean['nik'], 'M.9671');
      expect(antrean['nopol'], 'B 1234 XYZ');
    });
  }

  testWidgets('ditolak SAP saat dikirim ulang: tetap di antrean', (t) async {
    var online = false;
    await open(t, (req) {
      if (!online) throw const SocketException('down');
      if (req.method == 'GET') return okServer(req);
      return json({'status': false, 'message': 'error'});
    });
    await scanCode(t, id);
    online = true;
    await PendingScanService.syncAll();
    await t.pumpAndSettle();
    expect(await PendingScanService.contains(id), isTrue);
    expect(find.text('Berhasil discan'), findsNothing);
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

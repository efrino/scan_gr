import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../constants/api_constants.dart';
import 'api_client.dart';

/// Hasil satu panggilan `api/tag-fifo/*`. [code] dipakai untuk logika,
/// [message] adalah teks dari server.
class TagFifoResult {
  /// Kode buatan aplikasi, di luar daftar kode dari server.
  static const network = 'NETWORK';
  static const unavailable = 'UNAVAILABLE';
  static const serverError = 'SERVER_ERROR';

  final String code;
  final String message;
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> items;

  const TagFifoResult({
    required this.code,
    this.message = '',
    this.data = const {},
    this.items = const [],
  });

  bool get isReady => code == 'READY';
  bool get isPaired => code == 'PAIRED';
  bool get isAlreadyPaired => code == 'ALREADY_PAIRED';

  /// Gagal karena koneksi/server, bukan karena barangnya: boleh dicoba lagi.
  bool get canRetry => code == network || code == serverError;

  String text(String key) => data[key]?.toString().trim() ?? '';
}

/// Pencocokan label box ↔ TAG FIFO. Butuh server di setiap langkah, jadi tidak
/// masuk antrean offline seperti scan kedatangan.
class TagFifoService {
  TagFifoService._();

  /// Awalan QR TAG FIFO. QR label box berisi ID-nya saja, jadi awalan inilah
  /// yang membedakan keduanya (MSPIN `App\Libraries\TagFifoCode`).
  static const tagPrefix = 'TAG:';

  static const _timeout = Duration(seconds: 15);

  static bool isTag(String code) =>
      code.trim().toUpperCase().startsWith(tagPrefix);

  /// ID label box di dalam QR TAG FIFO.
  static String tagId(String code) =>
      isTag(code) ? code.trim().substring(tagPrefix.length) : code.trim();

  static Future<TagFifoResult> check(String labelbox) =>
      _post('check-labelbox', {'labelbox': labelbox});

  static Future<TagFifoResult> pair(String labelbox, String tag) =>
      _post('pair', {'labelbox': labelbox, 'tag': tag});

  static Future<TagFifoResult> history(DateTime date) => _run(
    () => ApiClient.get(
      Uri.parse(
        '${ApiConstants.baseUrl}/tag-fifo/pair-history',
      ).replace(queryParameters: {'date': formatDate(date)}),
    ),
  );

  static String formatDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static Future<TagFifoResult> _post(String path, Map<String, String> body) =>
      _run(
        () => ApiClient.post(
          Uri.parse('${ApiConstants.baseUrl}/tag-fifo/$path'),
          body: jsonEncode(body),
          timeout: _timeout,
        ),
      );

  static Future<TagFifoResult> _run(Future<dynamic> Function() send) async {
    try {
      final response = await send();
      final json = jsonDecode(response.body as String);
      if (json is! Map<String, dynamic>) {
        return const TagFifoResult(code: TagFifoResult.serverError);
      }
      final data = json['data'];
      return TagFifoResult(
        code: json['code'] is String
            ? json['code'] as String
            : TagFifoResult.serverError,
        message: json['message']?.toString() ?? '',
        data: data is Map<String, dynamic> ? data : const {},
        items: data is List
            ? data.whereType<Map<String, dynamic>>().toList()
            : const [],
      );
    } on UnauthorizedException {
      rethrow; // ApiClient sudah mengarahkan ke /login
    } on ApiResponseException catch (e) {
      return TagFifoResult(
        code: e.statusCode == 404
            ? TagFifoResult.unavailable
            : TagFifoResult.serverError,
      );
    } on FormatException {
      return const TagFifoResult(code: TagFifoResult.serverError);
    } catch (e) {
      debugPrint('[TagFifo] ✗ $e');
      return const TagFifoResult(code: TagFifoResult.network);
    }
  }
}

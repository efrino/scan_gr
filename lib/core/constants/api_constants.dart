class ApiConstants {
  /// Server utama: IP LAN production (HTTP). Hanya terjangkau dari jaringan
  /// kantor/gudang.
  static const String baseUrl =
      'http://192.168.10.157/portal-supplier/public/api';

  /// Cadangan lewat internet (HTTPS), server yang sama. Dipakai otomatis oleh
  /// ApiClient jika IP tidak terjangkau, timeout, atau error 5xx.
  static const String fallbackBaseUrl =
      'https://mspin.newarmada.biz/portal-supplier/public/api';
}

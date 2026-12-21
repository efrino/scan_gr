import 'package:flutter/material.dart';

/// Palet desain ulang. Satu warna, satu arti: navy = kepala halaman,
/// biru = yang bisa ditekan, hijau/merah/oranye = hasil scan saja.
class AppColors {
  AppColors._();

  static const navy = Color(0xFF0F2747);
  static const navyRaised = Color(0xFF1B3A66);
  static const onNavyMuted = Color(0xFFC7D2E3);
  static const background = Color(0xFFF2F4F7);
  static const camera = Color(0xFF232A36);

  static const text = Color(0xFF101828);
  static const textStrong = Color(0xFF344054);
  static const textSecondary = Color(0xFF475467);
  static const textMuted = Color(0xFF667085);
  static const border = Color(0xFFE4E7EC);
  static const borderInput = Color(0xFFD0D5DD);
  static const divider = Color(0xFFEAECF0);

  static const action = Color(0xFF1E4D8C);
  static const actionTint = Color(0xFFE6EDF7);
  static const actionBorder = Color(0xFFB4C6E0);
  static const onActionMuted = Color(0xFFD3DEEE);

  static const success = Color(0xFF067647);
  static const successTint = Color(0xFFE7F6EE);
  static const onSuccessMuted = Color(0xFFD1FADF);

  static const danger = Color(0xFFB42318);
  static const dangerTint = Color(0xFFFDECEA);
  static const onDangerMuted = Color(0xFFFEE4E2);

  static const warning = Color(0xFFB54708);
  static const warningTint = Color(0xFFFEF4E6);
  static const warningBorder = Color(0xFFF7C98B);
  static const warningText = Color(0xFF7A2E0E);
  static const warningTextStrong = Color(0xFF93370D);
  static const onWarningMuted = Color(0xFFFEF0C7);

  /// Font nomor/ID (label box, DN, NIK).
  static const mono = 'monospace';
}

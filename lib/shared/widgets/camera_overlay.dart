import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_colors.dart';

enum CameraPillKind { normal, busy, stopped, warning }

/// Petunjuk di atas bingkai kamera.
class CameraPill extends StatelessWidget {
  final String text;
  final String? detail;
  final CameraPillKind kind;

  const CameraPill(this.text, {super.key}) : kind = CameraPillKind.normal, detail = null;
  const CameraPill.busy(this.text, {super.key}) : kind = CameraPillKind.busy, detail = null;
  const CameraPill.stopped(this.text, {super.key})
    : kind = CameraPillKind.stopped,
      detail = null;
  const CameraPill.warning(this.text, {super.key, this.detail})
    : kind = CameraPillKind.warning;

  @override
  Widget build(BuildContext context) {
    if (kind == CameraPillKind.warning) {
      return Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.warningTint,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: AppColors.warning,
              size: 24,
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    style: const TextStyle(
                      color: AppColors.warningText,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style: const TextStyle(
                        color: AppColors.warningText,
                        fontSize: 14,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xB8101828),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kind == CameraPillKind.busy) ...[
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 2.5,
              ),
            ),
            const SizedBox(width: 10),
          ],
          if (kind == CameraPillKind.stopped) ...[
            const Icon(Icons.pause_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bingkai sudut di tengah kamera, petunjuk di atasnya. Redup saat kamera
/// berhenti (menunggu operator).
class CameraOverlay extends StatelessWidget {
  final Widget pill;
  final bool dimmed;
  final Widget? footer;

  const CameraOverlay({
    super.key,
    required this.pill,
    this.dimmed = false,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, c) {
          final size = math
              .min(240.0, math.min(c.maxWidth - 96, c.maxHeight - 120))
              .clamp(120.0, 240.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (dimmed) const ColoredBox(color: Colors.black54),
              Center(
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      pill,
                      const SizedBox(height: 16),
                      SizedBox.square(
                        dimension: size,
                        child: CustomPaint(
                          painter: _CornersPainter(
                            dimmed
                                ? Colors.white.withValues(alpha: 0.35)
                                : Colors.white,
                          ),
                        ),
                      ),
                      if (footer != null) ...[
                        const SizedBox(height: 16),
                        footer!,
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Tanda sekilas menutupi kamera: sesuatu berhasil terbaca. Terlihat dari
/// jarak lengan, tidak menahan scan berikutnya.
class ScanFlash extends StatelessWidget {
  final String title;
  final String detail;
  final String next;

  const ScanFlash({
    super.key,
    required this.title,
    required this.detail,
    required this.next,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Semantics(
        liveRegion: true,
        child: Container(
          color: AppColors.success,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(20),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 112,
                  height: 112,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: AppColors.success,
                    size: 80,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  detail,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
                const SizedBox(height: 14),
                Text(
                  next,
                  style: const TextStyle(
                    color: AppColors.onSuccessMuted,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CornersPainter extends CustomPainter {
  const _CornersPainter(this.color);
  final Color color;

  static const _len = 42.0;
  static const _stroke = 5.0;
  static const _r = Radius.circular(14);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = _stroke
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const s = _stroke / 2;
    final w = size.width, h = size.height;
    final r = _r.x;
    canvas
      ..drawPath(
        Path()
          ..moveTo(s, _len)
          ..lineTo(s, s + r)
          ..arcToPoint(Offset(s + r, s), radius: _r)
          ..lineTo(_len, s),
        p,
      )
      ..drawPath(
        Path()
          ..moveTo(w - _len, s)
          ..lineTo(w - s - r, s)
          ..arcToPoint(Offset(w - s, s + r), radius: _r)
          ..lineTo(w - s, _len),
        p,
      )
      ..drawPath(
        Path()
          ..moveTo(w - s, h - _len)
          ..lineTo(w - s, h - s - r)
          ..arcToPoint(Offset(w - s - r, h - s), radius: _r)
          ..lineTo(w - _len, h - s),
        p,
      )
      ..drawPath(
        Path()
          ..moveTo(_len, h - s)
          ..lineTo(s + r, h - s)
          ..arcToPoint(Offset(s, h - s - r), radius: _r)
          ..lineTo(s, h - _len),
        p,
      );
  }

  @override
  bool shouldRepaint(_CornersPainter old) => old.color != color;
}

/// Kamera ditolak atau gagal dibuka.
class CameraUnavailable extends StatelessWidget {
  const CameraUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.camera,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.no_photography_outlined,
                  color: Colors.white,
                  size: 40,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Kamera tidak bisa dibuka',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Izinkan akses kamera untuk GR Scanner di Setelan HP, lalu buka lagi menu ini.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.borderInput,
                  fontSize: 15,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 28),
              FilledButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Kembali ke Beranda'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

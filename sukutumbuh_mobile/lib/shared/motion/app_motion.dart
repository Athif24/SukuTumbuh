import 'package:flutter/widgets.dart';

/// Konstanta gerakan halus tahap 1, mengikuti gaya Cozy Pixel Art:
/// singkat, tidak berlebihan, dan bisa dimatikan lewat pengaturan aksesibilitas.
abstract final class AppMotion {
  static const Duration screenTransition = Duration(milliseconds: 250);
  static const Duration buttonPress = Duration(milliseconds: 100);
  static const Duration valueTween = Duration(milliseconds: 800);
  static const Duration shimmerCycle = Duration(milliseconds: 800);

  /// ~30 detik lalu berhenti: cukup lama untuk menunggu data, tetap finite
  /// sehingga animasi tidak berjalan selamanya.
  static const int shimmerCycles = 38;

  static const Curve curve = Curves.easeOut;
  static const Offset screenSlideOffset = Offset(0, 0.02);

  static bool reduceMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

}

/// Kunci kunjungan layar yang berubah tiap kali user berpindah tab atau
/// membuka/kembali dari halaman bertingkat. Diturunkan lewat InheritedWidget
/// agar widget angka memulai ulang dari 0 langsung pada frame pertama, tanpa
/// notifier global yang bisa memicu rebuild di fase build.
class ScreenVisitScope extends InheritedWidget {
  const ScreenVisitScope({
    super.key,
    required this.visitKey,
    required super.child,
  });

  final String visitKey;

  static String visitOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ScreenVisitScope>()?.visitKey ??
      '';

  @override
  bool updateShouldNotify(ScreenVisitScope oldWidget) =>
      oldWidget.visitKey != visitKey;
}

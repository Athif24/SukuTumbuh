import 'package:flutter/widgets.dart';

/// Konstanta gerakan halus tahap 1, mengikuti gaya Cozy Pixel Art:
/// singkat, tidak berlebihan, dan bisa dimatikan lewat pengaturan aksesibilitas.
abstract final class AppMotion {
  static const Duration screenTransition = Duration(milliseconds: 250);
  static const Duration buttonPress = Duration(milliseconds: 100);
  static const Duration valueTween = Duration(milliseconds: 600);
  static const Duration shimmerCycle = Duration(milliseconds: 800);

  /// ~30 detik lalu berhenti: cukup lama untuk menunggu data, tetap finite
  /// sehingga animasi tidak berjalan selamanya.
  static const int shimmerCycles = 38;

  static const Curve curve = Curves.easeOut;
  static const Offset screenSlideOffset = Offset(0, 0.02);

  static bool reduceMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Nilai terakhir yang benar-benar dilihat user untuk tiap slot angka selama
/// satu sesi akun. Objek ini dibuat ulang saat aplikasi dijalankan atau saat
/// akun diganti, sehingga tiap menu menghitung dari 0 tepat sekali.
class ValueMotionSession {
  final Map<String, int> _lastSeen = {};

  int? lastSeen(String key) => _lastSeen[key];

  void remember(String key, int value) => _lastSeen[key] = value;
}

final ValueMotionSession _fallbackSession = ValueMotionSession();

/// Membagikan [ValueMotionSession] ke seluruh widget angka di bawahnya.
class ValueMotionSessionScope extends InheritedWidget {
  const ValueMotionSessionScope({
    super.key,
    required this.session,
    required super.child,
  });

  final ValueMotionSession session;

  static ValueMotionSession of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ValueMotionSessionScope>()
          ?.session ??
      _fallbackSession;

  @override
  bool updateShouldNotify(ValueMotionSessionScope oldWidget) =>
      oldWidget.session != session;
}

/// Status layar yang sedang aktif di shell. Dipakai widget angka untuk
/// mengetahui apakah layarnya sedang terlihat sebelum menggerakkan nilai.
class ScreenVisitScope extends InheritedWidget {
  const ScreenVisitScope({
    super.key,
    required this.activeBranch,
    required this.shellVisible,
    required super.child,
  });

  final int activeBranch;
  final bool shellVisible;

  static ScreenVisitScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ScreenVisitScope>();

  /// True bila cabang [branch] sedang tampil dan tidak tertutup rute lain.
  /// Untuk layar di luar shell (mis. detail target), cukup cek rute sendiri.
  static bool isVisible(BuildContext context, {int? branch}) {
    final scope = maybeOf(context);
    final shellVisible = scope?.shellVisible ?? true;
    final branchVisible =
        branch == null || scope == null || scope.activeBranch == branch;
    return shellVisible &&
        branchVisible &&
        (ModalRoute.isCurrentOf(context) ?? false);
  }

  @override
  bool updateShouldNotify(ScreenVisitScope oldWidget) =>
      oldWidget.activeBranch != activeBranch ||
      oldWidget.shellVisible != shellVisible;
}

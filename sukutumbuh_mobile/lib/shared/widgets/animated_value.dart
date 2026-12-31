import 'package:flutter/material.dart';

import '../../core/utils/currency_formatter.dart';
import '../motion/app_motion.dart';

/// Menampilkan rupiah yang menghitung dari 0 tepat sekali per menu sejak
/// aplikasi dijalankan atau akun diganti. Saat menu dibuka kembali angka diam;
/// bila nominal berubah, bergerak sekali dari nilai terakhir yang dilihat ke
/// nilai baru hanya saat layar terlihat. Durasi 600 ms; di akhir nilai persis
/// sama dengan [value].
class AnimatedRupiah extends StatefulWidget {
  const AnimatedRupiah({
    super.key,
    required this.motionKey,
    required this.value,
    required this.style,
    this.branch,
    this.showPositiveSign = false,
    this.placeholder = '—',
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  /// Kunci unik slot angka dalam satu sesi akun (mis. 'beranda:saldo').
  final String motionKey;

  /// Indeks cabang bottom nav bila angka berada di dalam shell; null untuk
  /// halaman bertingkat di luar shell.
  final int? branch;
  final int? value;
  final TextStyle style;
  final bool showPositiveSign;
  final String placeholder;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<AnimatedRupiah> createState() => _AnimatedRupiahState();
}

class _AnimatedRupiahState extends State<AnimatedRupiah>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;
  int? _displayed;
  IntTween? _tween;
  bool? _wasVisible;
  ValueMotionSession? _lastSession;

  @override
  void initState() {
    super.initState();
    _displayed = widget.value;
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.valueTween,
    )..addStatusListener(_onStatus);
    _animation = CurvedAnimation(parent: _controller, curve: AppMotion.curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncVisibility();
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  int? get _currentValue =>
      _tween == null ? _displayed : _tween!.evaluate(_animation).round();

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        // Selama animasi, AsyncLoading sesaat bisa membuat widget.value null;
        // nilai akhir tetap diambil dari target tween yang sedang berjalan.
        _displayed = _tween?.end ?? widget.value;
        _tween = null;
      });
    }
  }

  void _syncVisibility() {
    final session = ValueMotionSessionScope.of(context);
    final visible = ScreenVisitScope.isVisible(context, branch: widget.branch);
    if (!visible) {
      if (_wasVisible == true) {
        final last = _tween?.end ?? _displayed;
        if (last != null) _lastSession?.remember(widget.motionKey, last);
        _controller.stop();
        _tween = null;
      }
      _wasVisible = false;
      _lastSession = session;
      return;
    }
    if (_wasVisible == true && identical(_lastSession, session)) return;
    _wasVisible = true;
    _lastSession = session;

    final target = widget.value;
    if (target == null) {
      _controller.stop();
      _tween = null;
      _displayed = null;
      return;
    }
    _animate(
      from: session.lastSeen(widget.motionKey) ?? 0,
      to: target,
      session: session,
    );
  }

  void _animate({
    required int from,
    required int to,
    required ValueMotionSession session,
  }) {
    session.remember(widget.motionKey, to);
    if (AppMotion.reduceMotion(context) || from == to) {
      _controller.stop();
      _tween = null;
      _displayed = to;
      return;
    }
    _tween = IntTween(begin: from, end: to);
    _displayed = from;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(AnimatedRupiah oldWidget) {
    super.didUpdateWidget(oldWidget);
    final session = ValueMotionSessionScope.of(context);
    if (oldWidget.motionKey != widget.motionKey) {
      _controller.stop();
      _tween = null;
      _displayed = null;
      _wasVisible = null;
      _lastSession = null;
      _syncVisibility();
      return;
    }
    if (oldWidget.value == widget.value) return;
    // Perubahan saat layar tidak terlihat (sebelumnya maupun pada frame ini)
    // ditunda sampai _syncVisibility melihat layar tampil, agar bergerak dari
    // nilai terakhir yang benar-benar dilihat.
    if (_wasVisible != true ||
        !ScreenVisitScope.isVisible(context, branch: widget.branch)) {
      return;
    }

    if (widget.value == null) {
      // load() yang memancarkan AsyncLoading sesaat setelah data datang
      // tidak boleh memutus animasi yang sedang berjalan.
      if (_tween != null && _tween!.end != 0) return;
      _controller.stop();
      _tween = null;
      _displayed = null;
      return;
    }

    final from =
        _tween?.end ?? _displayed ?? session.lastSeen(widget.motionKey) ?? 0;
    _animate(from: from, to: widget.value!, session: session);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final value = _currentValue;
        return Text(
          value == null
              ? widget.placeholder
              : '${widget.showPositiveSign && value > 0 ? '+' : ''}'
                    '${formatRupiah(value)}',
          textAlign: widget.textAlign,
          maxLines: widget.maxLines,
          overflow: widget.overflow,
          style: widget.style,
        );
      },
    );
  }
}

/// Menggerakkan nominal terkumpul dari 0 ke nilai data tepat sekali per menu
/// sejak aplikasi dijalankan atau akun diganti, dengan nominal target tetap
/// (agar bar benar-benar terisi dari kosong). Saat menu dibuka kembali angka
/// diam; bila nominal berubah, bergerak dari nilai terakhir yang dilihat ke
/// nilai baru hanya saat layar terlihat. Durasi 600 ms, akhir persis data.
class AnimatedSavingsProgress extends StatefulWidget {
  const AnimatedSavingsProgress({
    super.key,
    required this.motionKey,
    required this.savedAmount,
    required this.targetAmount,
    required this.builder,
    this.branch,
  });

  /// Kunci unik slot progres dalam satu sesi akun (mis. 'target-detail:t1').
  final String motionKey;
  final int? branch;
  final int savedAmount;
  final int targetAmount;
  final Widget Function(BuildContext context, int savedAmount, int targetAmount)
  builder;

  @override
  State<AnimatedSavingsProgress> createState() =>
      _AnimatedSavingsProgressState();
}

class _AnimatedSavingsProgressState extends State<AnimatedSavingsProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;
  int _saved = 0;
  int _target = 0;
  IntTween? _savedTween;
  bool? _wasVisible;
  ValueMotionSession? _lastSession;

  @override
  void initState() {
    super.initState();
    _saved = widget.savedAmount;
    _target = widget.targetAmount;
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.valueTween,
    )..addStatusListener(_onStatus);
    _animation = CurvedAnimation(parent: _controller, curve: AppMotion.curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncVisibility();
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  int get _currentSaved =>
      _savedTween == null ? _saved : _savedTween!.evaluate(_animation).round();

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        _saved = _savedTween?.end ?? widget.savedAmount;
        _target = widget.targetAmount;
        _savedTween = null;
      });
    }
  }

  void _syncVisibility() {
    final session = ValueMotionSessionScope.of(context);
    final visible = ScreenVisitScope.isVisible(context, branch: widget.branch);
    if (!visible) {
      if (_wasVisible == true) {
        _lastSession?.remember(widget.motionKey, _savedTween?.end ?? _saved);
        _controller.stop();
        _savedTween = null;
      }
      _wasVisible = false;
      _lastSession = session;
      return;
    }
    if (_wasVisible == true && identical(_lastSession, session)) return;
    _wasVisible = true;
    _lastSession = session;
    _animate(
      from: session.lastSeen(widget.motionKey) ?? 0,
      to: widget.savedAmount,
      target: widget.targetAmount,
      session: session,
    );
  }

  void _animate({
    required int from,
    required int to,
    required int target,
    required ValueMotionSession session,
  }) {
    session.remember(widget.motionKey, to);
    if (AppMotion.reduceMotion(context) || from == to) {
      _controller.stop();
      _savedTween = null;
      _saved = to;
      _target = target;
      return;
    }
    _savedTween = IntTween(begin: from, end: to);
    _saved = from;
    _target = target;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(AnimatedSavingsProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    final session = ValueMotionSessionScope.of(context);
    if (oldWidget.motionKey != widget.motionKey) {
      _controller.stop();
      _savedTween = null;
      _wasVisible = null;
      _lastSession = null;
      _syncVisibility();
      return;
    }
    if (oldWidget.savedAmount == widget.savedAmount &&
        oldWidget.targetAmount == widget.targetAmount) {
      return;
    }
    if (_wasVisible != true ||
        !ScreenVisitScope.isVisible(context, branch: widget.branch)) {
      return;
    }

    if (AppMotion.reduceMotion(context)) {
      _controller.stop();
      _savedTween = null;
      _saved = widget.savedAmount;
      _target = widget.targetAmount;
      session.remember(widget.motionKey, widget.savedAmount);
      return;
    }

    final from = _savedTween?.end ?? _saved;
    _animate(
      from: from,
      to: widget.savedAmount,
      target: widget.targetAmount,
      session: session,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => widget.builder(context, _currentSaved, _target),
    );
  }
}

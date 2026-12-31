import 'package:flutter/material.dart';

import '../../core/utils/currency_formatter.dart';
import '../motion/app_motion.dart';

/// Menampilkan rupiah yang menghitung dari 0 setiap kali layar dibuka/dikunjungi
/// kembali, lalu bergerak dari nilai lama ke nilai baru bila nominal berubah
/// selagi layar terbuka. Durasi 800 ms; di akhir nilai persis sama dengan [value].
class AnimatedRupiah extends StatefulWidget {
  const AnimatedRupiah({
    super.key,
    required this.value,
    required this.style,
    this.showPositiveSign = false,
    this.placeholder = '—',
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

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
  String? _lastVisit;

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
    final visit = ScreenVisitScope.visitOf(context);
    if (visit == _lastVisit) return;
    _lastVisit = visit;
    _replayFromZero();
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  int? get _currentValue => _tween == null
      ? _displayed
      : _tween!.evaluate(_animation).round();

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

  void _replayFromZero() {
    final target = widget.value;
    if (target == null || target == 0 || AppMotion.reduceMotion(context)) {
      _controller.stop();
      _tween = null;
      _displayed = target;
      return;
    }
    _tween = IntTween(begin: 0, end: target);
    _displayed = 0;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(AnimatedRupiah oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;

    if (widget.value == null) {
      // load() yang memancarkan AsyncLoading sesaat setelah data datang
      // tidak boleh memutus animasi dari 0 yang sedang berjalan.
      if (_tween != null && _tween!.end != 0) return;
      _controller.stop();
      _tween = null;
      _displayed = null;
      return;
    }

    if (oldWidget.value == null || AppMotion.reduceMotion(context)) {
      _replayFromZero();
      return;
    }

    _tween = IntTween(begin: _currentValue, end: widget.value!);
    _controller.forward(from: 0);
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

/// Menggerakkan nominal terkumpul dari 0 ke nilai data setiap kali layar
/// dibuka/dikunjungi kembali, dengan nominal target tetap (agar bar benar-benar
/// terisi dari kosong), lalu bergerak dari nilai lama ke nilai baru bila
/// nominal berubah selagi layar terbuka. Durasi 800 ms, akhir persis data.
class AnimatedSavingsProgress extends StatefulWidget {
  const AnimatedSavingsProgress({
    super.key,
    required this.savedAmount,
    required this.targetAmount,
    required this.builder,
  });

  final int savedAmount;
  final int targetAmount;
  final Widget Function(
    BuildContext context,
    int savedAmount,
    int targetAmount,
  ) builder;

  @override
  State<AnimatedSavingsProgress> createState() =>
      _AnimatedSavingsProgressState();
}

class _AnimatedSavingsProgressState extends State<AnimatedSavingsProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;
  late int _saved;
  late int _target;
  IntTween? _savedTween;
  IntTween? _targetTween;
  String? _lastVisit;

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
    final visit = ScreenVisitScope.visitOf(context);
    if (visit == _lastVisit) return;
    _lastVisit = visit;
    _replayFromZero();
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  int get _currentSaved => _savedTween == null
      ? _saved
      : _savedTween!.evaluate(_animation).round();

  int get _currentTarget => _targetTween == null
      ? _target
      : _targetTween!.evaluate(_animation).round();

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() {
        _saved = widget.savedAmount;
        _target = widget.targetAmount;
        _savedTween = null;
        _targetTween = null;
      });
    }
  }

  void _replayFromZero() {
    if (AppMotion.reduceMotion(context) || widget.savedAmount == 0) {
      _controller.stop();
      _savedTween = null;
      _targetTween = null;
      _saved = widget.savedAmount;
      _target = widget.targetAmount;
      return;
    }
    _target = widget.targetAmount;
    _savedTween = IntTween(begin: 0, end: widget.savedAmount);
    _targetTween = null;
    _saved = 0;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(AnimatedSavingsProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.savedAmount == widget.savedAmount &&
        oldWidget.targetAmount == widget.targetAmount) {
      return;
    }

    if (AppMotion.reduceMotion(context)) {
      _controller.stop();
      _savedTween = null;
      _targetTween = null;
      _saved = widget.savedAmount;
      _target = widget.targetAmount;
      return;
    }

    _savedTween = IntTween(begin: _currentSaved, end: widget.savedAmount);
    _targetTween = oldWidget.targetAmount == widget.targetAmount
        ? null
        : IntTween(begin: _currentTarget, end: widget.targetAmount);
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) =>
          widget.builder(context, _currentSaved, _currentTarget),
    );
  }
}

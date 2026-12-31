import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../motion/app_motion.dart';

/// Jarak gerak jari yang dianggap mulai scroll, bukan tekan tombol.
const double _kScrollCancelSlop = 10;

/// Bayangan keras ala pixel (offset, tanpa blur) untuk tombol/kartu kecil.
/// Saat child interactif ditekan, child turun mengikuti bayangan ~100 ms.
class HardShadow extends StatefulWidget {
  const HardShadow({
    super.key,
    required this.child,
    this.color = AppColors.border,
    this.offset = AppDecorations.shadowOffset,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(AppDecorations.radius),
    ),
    this.interactive,
  });

  final Widget child;
  final Color color;
  final Offset offset;
  final BorderRadius borderRadius;

  /// Null = deteksi otomatis dari child; true/false = paksa aktif/diam.
  /// Dipakai bila child membungkus InkWell di dalam widget kustom (kartu).
  final bool? interactive;

  @override
  State<HardShadow> createState() => _HardShadowState();
}

class _HardShadowState extends State<HardShadow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;
  Offset? _downPosition;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.buttonPress,
    );
    _animation = CurvedAnimation(parent: _controller, curve: AppMotion.curve);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canPress =>
      (widget.interactive ?? _interactiveEnabled(widget.child)) &&
      !AppMotion.reduceMotion(context);

  void _onPointerDown(PointerDownEvent event) {
    if (!_canPress) return;
    if (event.kind != PointerDeviceKind.touch &&
        event.kind != PointerDeviceKind.stylus &&
        event.buttons != kPrimaryButton) {
      return;
    }
    _downPosition = event.position;
    _pressed = true;
    _controller.forward();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pressed || _downPosition == null) return;
    if ((event.position - _downPosition!).distance > _kScrollCancelSlop) {
      _cancelPress();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_pressed) return;
    _pressed = false;
    _downPosition = null;
    _controller.reverse();
  }

  void _cancelPress() {
    if (!_pressed && _downPosition == null) return;
    _pressed = false;
    _downPosition = null;
    _controller.reset();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = _animation.value;
        return Listener(
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: (_) => _cancelPress(),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius,
              boxShadow: [
                BoxShadow(
                  color: widget.color,
                  offset: widget.offset * (1 - progress),
                  blurRadius: 0,
                ),
              ],
            ),
            // Transform selalu dipasang agar topologi subtree tidak berubah
            // saat ditekan; mengganti child dengan Transform secara bersyarat
            // akan mematikan TapGestureRecognizer di tengah gestur.
            child: Transform.translate(
              offset: widget.offset * progress,
              child: child!,
            ),
          ),
        );
      },
    );
  }
}

/// Mencegah efek tekan pada container statis (mis. dialog) atau tombol disabled.
bool _interactiveEnabled(Widget widget, [int depth = 0]) {
  if (depth > 6) return false;
  if (widget is ButtonStyleButton) return widget.onPressed != null;
  if (widget is InkWell) {
    return widget.onTap != null ||
        widget.onDoubleTap != null ||
        widget.onLongPress != null;
  }
  if (widget is GestureDetector) {
    return widget.onTap != null ||
        widget.onDoubleTap != null ||
        widget.onLongPress != null;
  }

  final Widget? next = switch (widget) {
    Container() => widget.child,
    DecoratedBox() => widget.child,
    Padding() => widget.child,
    ConstrainedBox() => widget.child,
    Center() => widget.child,
    SizedBox() => widget.child,
    Align() => widget.child,
    Semantics() => widget.child,
    Listener() => widget.child,
    KeyedSubtree() => widget.child,
    RepaintBoundary() => widget.child,
    _ => null,
  };
  return next != null && _interactiveEnabled(next, depth + 1);
}

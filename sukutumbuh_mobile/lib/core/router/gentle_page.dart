import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../shared/motion/app_motion.dart';

/// Membungkus builder rute dengan transisi fade + geser tipis 250 ms yang
/// seragam di semua layar. Saat reduce motion aktif, langsung tampil tanpa
/// animasi.
GoRouterPageBuilder gentlePageBuilder(GoRouterWidgetBuilder builder) {
  return (context, state) {
    final reduceMotion = AppMotion.reduceMotion(context);

    return CustomTransitionPage<void>(
      key: state.pageKey,
      name: state.name ?? state.path,
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
      },
      restorationId: state.pageKey.value,
      child: builder(context, state),
      transitionDuration:
          reduceMotion ? Duration.zero : AppMotion.screenTransition,
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : AppMotion.screenTransition,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (AppMotion.reduceMotion(context)) return child;
        final curved = CurvedAnimation(parent: animation, curve: AppMotion.curve);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: AppMotion.screenSlideOffset,
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  };
}

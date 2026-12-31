import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/motion/app_motion.dart';

class MainShellScreen extends StatelessWidget {
  const MainShellScreen({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _onTap(BuildContext context, int index) {
    if (index == 0) {
      // Selalu kembali ke root Beranda (termasuk dari /profile).
      context.go('/');
      return;
    }
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    const items = <_NavItem>[
      _NavItem(icon: Icons.home_outlined, activeIcon: Icons.home, label: 'Beranda'),
      _NavItem(icon: Icons.receipt_long_outlined, activeIcon: Icons.receipt_long, label: 'Riwayat'),
      _NavItem(icon: Icons.add_circle_outline, activeIcon: Icons.add_circle, label: 'Catat'),
      _NavItem(icon: Icons.bar_chart_outlined, activeIcon: Icons.bar_chart, label: 'Statistik'),
      _NavItem(icon: Icons.savings_outlined, activeIcon: Icons.savings, label: 'Nabung'),
    ];

    final location = GoRouterState.of(context).uri.path;
    final onProfile = location == '/profile';
    final current = navigationShell.currentIndex;
    final atBeranda = current == 0 && !onProfile;
    // isCurrent di level shell ikut berubah saat rute bertingkat (mis. detail
    // target) di-push/di-pop di navigator root, sehingga layar di bawahnya
    // mendapat sinyal kunjungan ulang tepat sebelum frame pertama ditampilkan.
    final visitKey = '$current:${GoRouterState.of(context).uri}:'
        '${ModalRoute.isCurrentOf(context)}';

    return ScreenVisitScope(
      visitKey: visitKey,
      child: PopScope(
      canPop: atBeranda,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !atBeranda) context.go('/');
      },
      child: Scaffold(
        body: navigationShell,
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(
              top: BorderSide(color: AppColors.border, width: 2),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: List.generate(items.length, (index) {
                  final item = items[index];
                  final selected = !onProfile && index == current;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: InkWell(
                        onTap: () => _onTap(context, index),
                        borderRadius: BorderRadius.circular(AppDecorations.radius),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                          decoration: BoxDecoration(
                            color: selected ? AppColors.primary : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppDecorations.radius),
                            border: Border.all(
                              color: selected ? AppColors.border : Colors.transparent,
                              width: selected ? 1.5 : 0,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                selected ? item.activeIcon : item.icon,
                                size: 22,
                                color: selected ? Colors.white : AppColors.border,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: selected ? Colors.white : AppColors.border,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/models/queued_transaction.dart';
import '../models/savings_entry.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';
import '../widgets/savings_entry_tile.dart';
import 'savings_entry_form_screen.dart';

class SavingsTargetDetailScreen extends ConsumerStatefulWidget {
  const SavingsTargetDetailScreen({super.key, required this.targetId});

  final String targetId;

  @override
  ConsumerState<SavingsTargetDetailScreen> createState() =>
      _SavingsTargetDetailScreenState();
}

class _SavingsTargetDetailScreenState
    extends ConsumerState<SavingsTargetDetailScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(savingsViewControllerProvider.notifier);
      if (!ref.read(savingsViewControllerProvider).hasLoaded) {
        controller.load();
      }
      controller.loadEntries(widget.targetId);
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 200) {
      ref
          .read(savingsViewControllerProvider.notifier)
          .loadMoreEntries(widget.targetId);
    }
  }

  Future<void> _refresh() async {
    await ref
        .read(savingsViewControllerProvider.notifier)
        .loadEntries(widget.targetId, force: true);
  }

  Future<void> _onEntryTap(SavingsEntryView entry) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        side: BorderSide(color: AppColors.border, width: 2),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${entry.type.label} ${formatRupiah(entry.amount)}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Entri tidak dapat diubah. Hapus lalu catat ulang bila perlu.',
                style: TextStyle(fontSize: 12, color: AppColors.border),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: AppColors.error,
                ),
                title: const Text(
                  'Hapus',
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () => Navigator.of(context).pop('delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action != 'delete') return;
    await _confirmDeleteEntry(entry);
  }

  Future<void> _confirmDeleteEntry(SavingsEntryView entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus entri?'),
        content: Text(
          entry.queueItem?.status == QueueStatus.failed
              ? 'Entri gagal ini akan dibuang dari antrean.'
              : '${entry.type.label} ${formatRupiah(entry.amount)} akan dihapus. '
                    'Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final controller = ref.read(savingsQueueControllerProvider.notifier);
      if (entry.queueItem?.status == QueueStatus.failed) {
        await controller.discardFailed(entry.id);
      } else {
        await controller.deleteEntry(entry.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Entri berhasil dihapus')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(savingsErrorMessage(error))));
    }
  }

  Future<void> _confirmDeleteTarget(SavingsTargetView target) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus target?'),
        content: Text(
          'Target "${target.name}" beserta seluruh riwayatnya akan dihapus. '
          'Uang yang terkumpul kembali ke saldo tersedia. '
          'Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final controller = ref.read(savingsQueueControllerProvider.notifier);
      if (target.queueStatus == QueueStatus.failed) {
        await controller.discardFailed(target.id);
      } else {
        await controller.deleteTarget(target.id);
      }
      if (!mounted) return;
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(savingsErrorMessage(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewState = ref.watch(savingsViewControllerProvider);
    final target = viewState.targets
        .where((e) => e.id == widget.targetId)
        .firstOrNull;
    final entriesState =
        viewState.entriesByTarget[widget.targetId] ??
        const SavingsEntriesState();
    final notice = ref.watch(savingsSyncNoticeProvider);
    final canEditTarget =
        target != null &&
        (!target.isQueuedTarget ||
            (target.queueStatus != QueueStatus.sending &&
                target.queueStatus != QueueStatus.failed &&
                target.queueStatus != QueueStatus.pendingDelete));

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: target?.name ?? 'Detail Target',
              showBack: true,
              onBack: () => context.pop(),
              action: target != null
                  ? IconButton(
                      onPressed: () => _confirmDeleteTarget(target),
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Hapus target',
                    )
                  : null,
            ),
            Expanded(
              child: target == null
                  ? Center(
                      child: viewState.hasLoaded || viewState.error != null
                          ? const Text('Target tidak ditemukan')
                          : const CircularProgressIndicator(),
                    )
                  : RefreshIndicator(
                      onRefresh: _refresh,
                      child: ListView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          if (notice != null) ...[
                            ErrorBanner(message: notice),
                            TextButton(
                              onPressed: () => ref
                                  .read(savingsSyncNoticeProvider.notifier)
                                  .clear(),
                              child: const Text('Tutup pesan'),
                            ),
                            const SizedBox(height: 8),
                          ],
                          _TargetSummaryCard(target: target),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: AppButton(
                                  label: 'Setor',
                                  icon: Icons.add,
                                  onPressed: () => context.push(
                                    '/savings/entries/new',
                                    extra: SavingsEntryFormArgs(
                                      target: target,
                                      type: SavingsEntryType.deposit,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: AppButton(
                                  label: 'Tarik',
                                  icon: Icons.remove,
                                  backgroundColor: AppColors.gold,
                                  onPressed: () => context.push(
                                    '/savings/entries/new',
                                    extra: SavingsEntryFormArgs(
                                      target: target,
                                      type: SavingsEntryType.withdraw,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (canEditTarget) ...[
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: () => context.push(
                                  '/savings/targets/edit',
                                  extra: target,
                                ),
                                child: const Text('Ubah target'),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Text(
                            'Riwayat',
                            style: Theme.of(context).textTheme.headlineLarge,
                          ),
                          const SizedBox(height: 8),
                          if (entriesState.isLoading &&
                              entriesState.items.isEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          ] else if (entriesState.error != null &&
                              entriesState.items.isEmpty) ...[
                            AppCard(
                              child: Column(
                                children: [
                                  ErrorBanner(
                                    message: savingsErrorMessage(
                                      entriesState.error,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  HardShadow(
                                    child: OutlinedButton(
                                      onPressed: _refresh,
                                      child: const Text('Coba Lagi'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (entriesState.items.isEmpty) ...[
                            AppCard(
                              child: Column(
                                children: [
                                  const Icon(
                                    Icons.history,
                                    size: 40,
                                    color: AppColors.border,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    entriesState.needsOnlineForMore
                                        ? 'Riwayat belum dimuat. Periksa koneksi internet.'
                                        : 'Belum ada setoran atau penarikan.',
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ] else ...[
                            AppCard(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 4,
                              ),
                              child: Column(
                                children: [
                                  for (
                                    int i = 0;
                                    i < entriesState.items.length;
                                    i++
                                  ) ...[
                                    if (i > 0) const Divider(height: 1),
                                    SavingsEntryTile(
                                      entry: entriesState.items[i],
                                      onTap: () =>
                                          _onEntryTap(entriesState.items[i]),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (entriesState.needsOnlineForMore) ...[
                              const SizedBox(height: 8),
                              const Text(
                                'Halaman berikutnya memerlukan koneksi internet.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: AppColors.border,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                            if (entriesState.hasMore) ...[
                              const SizedBox(height: 12),
                              entriesState.isLoadingMore
                                  ? const Center(
                                      child: CircularProgressIndicator(),
                                    )
                                  : HardShadow(
                                      child: OutlinedButton(
                                        onPressed: () => ref
                                            .read(
                                              savingsViewControllerProvider
                                                  .notifier,
                                            )
                                            .loadMoreEntries(widget.targetId),
                                        child: const Text('Muat lebih banyak'),
                                      ),
                                    ),
                            ],
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TargetSummaryCard extends StatelessWidget {
  const _TargetSummaryCard({required this.target});

  final SavingsTargetView target;

  @override
  Widget build(BuildContext context) {
    final percent = savingsPercent(target.savedAmount, target.targetAmount);
    final progress = savingsProgress(target.savedAmount, target.targetAmount);
    final remaining = savingsRemaining(target.savedAmount, target.targetAmount);
    final badgeColor = target.queueStatus == QueueStatus.failed
        ? AppColors.error
        : AppColors.gold;

    return AppCard(
      color: AppColors.goldLight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Terkumpul',
            style: TextStyle(
              color: AppColors.border,
              fontFamily: AppFonts.title,
              fontSize: 10,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatRupiah(target.savedAmount),
              style: const TextStyle(
                color: AppColors.primary,
                fontFamily: AppFonts.title,
                fontSize: 16,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'dari ${formatRupiah(target.targetAmount)}  •  $percent%',
            style: const TextStyle(
              color: AppColors.border,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: Container(
              height: 12,
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(
                  color: AppColors.border,
                  width: AppDecorations.borderWidth,
                ),
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: progress,
                  child: Container(color: AppColors.primary),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            remaining > 0
                ? 'Kurang ${formatRupiah(remaining)} lagi'
                : 'Target tercapai',
            style: const TextStyle(
              color: AppColors.border,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          if (target.statusBadge != null) ...[
            const SizedBox(height: 6),
            Text(
              target.statusBadge!,
              style: TextStyle(
                color: badgeColor,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

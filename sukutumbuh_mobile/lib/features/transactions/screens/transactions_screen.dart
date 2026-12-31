import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../../shared/widgets/skeleton_shimmer.dart';
import '../../../shared/widgets/top_loading_bar.dart';
import '../../auth/screens/login_screen.dart';
import '../models/queued_transaction.dart';
import '../models/transaction.dart';
import '../providers/offline_sync_controller.dart';
import '../providers/transactions_providers.dart';
import '../utils/transaction_error_messages.dart';
import '../widgets/transaction_tile.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(transactionsListControllerProvider.notifier).load();
      }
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
      ref.read(transactionsListControllerProvider.notifier).loadMore();
    }
  }

  Future<void> _refresh() async {
    await ref.read(offlineSyncControllerProvider.notifier).sync();
    await ref.read(transactionsListControllerProvider.notifier).refresh();
  }

  Future<void> _setFilter(TransactionFilter filter) async {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    await ref.read(transactionsListControllerProvider.notifier).setFilter(filter);
  }

  Future<void> _onItemTap(TransactionItem tx) async {
    final queued = ref.read(offlineQueueLookupProvider)[tx.id];
    final isFailed = queued?.status == QueueStatus.failed;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        side: BorderSide(color: AppColors.border, width: 2),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tx.description,
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.edit_outlined, color: AppColors.border),
                  title: Text(isFailed ? 'Perbaiki' : 'Ubah'),
                  onTap: () => Navigator.of(context).pop('edit'),
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: AppColors.error),
                  title: const Text(
                    'Hapus',
                    style: TextStyle(color: AppColors.error),
                  ),
                  onTap: () => Navigator.of(context).pop('delete'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    if (action == 'edit') {
      await context.push<bool>('/transactions/edit', extra: tx);
    } else if (action == 'delete') {
      await _confirmDelete(tx, isQueued: queued != null);
    }
  }

  Future<void> _confirmDelete(TransactionItem tx,
      {required bool isQueued}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus catatan?'),
        content: Text(
          isQueued
              ? 'Catatan "${tx.description}" akan dihapus dari antrean.'
              : 'Catatan "${tx.description}" akan dihapus. Tindakan ini tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          HardShadow(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Hapus'),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await ref.read(transactionMutationControllerProvider.notifier).delete(
            tx.id,
            previousDate: tx.date,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Catatan berhasil dihapus')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mapTransactionError(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(transactionsListControllerProvider);
    final controller = ref.read(transactionsListControllerProvider.notifier);
    final filter = controller.filter;
    final offlineStatus = ref.watch(offlineStatusProvider);
    final queued = ref.watch(offlineQueueLookupProvider);

    return TopLoadingBar(
      active: state.isLoading,
      child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppTopBar(title: 'Riwayat'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (offlineStatus.isOffline) ...[
                  AppCard(
                    color: AppColors.goldLight,
                    padding: const EdgeInsets.all(12),
                    child: const Text(
                      'Offline, data terakhir',
                      style: TextStyle(
                        color: AppColors.border,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (state.error != null && state.items.isEmpty) ...[
                  ErrorBanner(message: mapTransactionError(state.error!)),
                  const SizedBox(height: 12),
                  HardShadow(
                    child: OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Coba Lagi'),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _FilterBar(
              selected: filter,
              onSelected: _setFilter,
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: _buildBody(state, queued),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildBody(
    TransactionListState state,
    Map<String, QueuedTransaction> queued,
  ) {
    if (state.isLoading && state.items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          SkeletonShimmer.transactionCards(count: 3),
        ],
      );
    }

    if (state.error != null && state.items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
      );
    }

    if (state.items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: const [
          SizedBox(height: 60),
          AppCard(
            child: Column(
              children: [
                Icon(Icons.receipt_long_outlined, size: 48, color: AppColors.border),
                SizedBox(height: 12),
                Text(
                  'Belum ada catatan',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 6),
                Text(
                  'Catatan transaksi kamu akan muncul di sini.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: state.items.length + (state.isLoadingMore ? 1 : 0),
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        if (index >= state.items.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final tx = state.items[index];
        return HardShadow(
          interactive: true,
          child: AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: TransactionTile(
              transaction: tx,
              onTap: () => _onItemTap(tx),
              queueStatus: queued[tx.id]?.status,
              failureReason: queued[tx.id]?.failureReason,
            ),
          ),
        );
      },
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.selected, required this.onSelected});

  final TransactionFilter selected;
  final ValueChanged<TransactionFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: TransactionFilter.values.map((filter) {
        final isSelected = filter == selected;
        final color = switch (filter) {
          TransactionFilter.all => AppColors.border,
          TransactionFilter.income => AppColors.primary,
          TransactionFilter.expense => AppColors.error,
        };
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: HardShadow(
              child: InkWell(
                onTap: () => onSelected(filter),
                borderRadius: BorderRadius.circular(AppDecorations.radius),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: isSelected ? color : AppColors.surface,
                    borderRadius: BorderRadius.circular(AppDecorations.radius),
                    border: Border.all(color: AppColors.border, width: 2),
                  ),
                  child: Text(
                    filter.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isSelected ? Colors.white : AppColors.border,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

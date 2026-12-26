import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../models/queued_transaction.dart';
import '../models/transaction.dart';

class TransactionTile extends StatelessWidget {
  const TransactionTile({
    super.key,
    required this.transaction,
    this.onTap,
    this.queueStatus,
    this.failureReason,
  });

  final TransactionItem transaction;
  final VoidCallback? onTap;
  final QueueStatus? queueStatus;
  final String? failureReason;

  @override
  Widget build(BuildContext context) {
    final isIncome = transaction.isIncome;
    final amountColor = isIncome ? AppColors.primary : AppColors.error;
    final sign = isIncome ? '+' : '−';
    final amountText = '$sign${formatRupiah(transaction.amount)}';
    final badge = switch (queueStatus) {
      QueueStatus.pending || QueueStatus.sending => 'Menunggu terkirim',
      QueueStatus.failed => failureReason == null || failureReason!.isEmpty
          ? 'Gagal'
          : 'Gagal: $failureReason',
      QueueStatus.pendingDelete || null => null,
    };
    final badgeColor = queueStatus == QueueStatus.failed
        ? AppColors.error
        : AppColors.gold;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    transaction.description,
                    style: const TextStyle(
                      color: AppColors.border,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    DateFormatter.displayIdFromYmd(transaction.date),
                    style: TextStyle(
                      color: AppColors.border.withValues(alpha: 0.75),
                      fontSize: 12,
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      badge,
                      style: TextStyle(
                        color: badgeColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  amountText,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: amountColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    fontFamily: 'PressStart2P',
                    height: 1.6,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

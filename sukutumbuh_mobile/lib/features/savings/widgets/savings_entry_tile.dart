import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_formatter.dart';
import '../../transactions/models/queued_transaction.dart';
import '../models/savings_entry.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';

class SavingsEntryTile extends StatelessWidget {
  const SavingsEntryTile({
    super.key,
    required this.entry,
    this.onTap,
  });

  final SavingsEntryView entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDeposit = entry.type == SavingsEntryType.deposit;
    final amountColor = isDeposit ? AppColors.primary : AppColors.error;
    final amountText =
        '${isDeposit ? '+' : '−'}${formatRupiah(entry.amount)}';
    final badgeColor = entry.queueItem?.status == QueueStatus.failed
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
                    entry.note.isEmpty ? entry.type.label : entry.note,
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
                    DateFormatter.displayIdFromYmd(entry.date),
                    style: TextStyle(
                      color: AppColors.border.withValues(alpha: 0.75),
                      fontSize: 12,
                    ),
                  ),
                  if (entry.statusBadge != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      entry.statusBadge!,
                      style: TextStyle(
                        color: badgeColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                    if (entry.queueItem?.status == QueueStatus.failed &&
                        entry.failureReason != null &&
                        entry.failureReason!.isNotEmpty)
                      Text(
                        entry.failureReason!,
                        style: const TextStyle(
                          color: AppColors.error,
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

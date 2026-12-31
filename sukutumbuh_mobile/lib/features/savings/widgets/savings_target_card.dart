import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/animated_value.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../transactions/models/queued_transaction.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';

class SavingsTargetCard extends StatelessWidget {
  const SavingsTargetCard({super.key, required this.target, this.onTap});

  final SavingsTargetView target;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final badgeColor = target.queueStatus == QueueStatus.failed
        ? AppColors.error
        : AppColors.gold;

    return HardShadow(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDecorations.radius),
        child: AppCard(
          padding: const EdgeInsets.all(12),
          color: AppColors.goldLight,
          child: AnimatedSavingsProgress(
            motionKey: 'target-card:${target.id}',
            branch: 4,
            savedAmount: target.savedAmount,
            targetAmount: target.targetAmount,
            builder: (context, savedAmount, targetAmount) {
              final percent = savingsPercent(savedAmount, targetAmount);
              final progress = savingsProgress(savedAmount, targetAmount);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          target.name,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(color: AppColors.border),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$percent%',
                        style: const TextStyle(
                          fontFamily: AppFonts.title,
                          fontSize: 11,
                          color: AppColors.border,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: Container(
                      height: 16,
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
                          child: Container(color: AppColors.gold),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${formatRupiah(savedAmount)} dari '
                    '${formatRupiah(targetAmount)}',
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
                    if (target.queueStatus == QueueStatus.failed &&
                        target.failureReason != null &&
                        target.failureReason!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          target.failureReason!,
                          style: TextStyle(
                            color: AppColors.error,
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

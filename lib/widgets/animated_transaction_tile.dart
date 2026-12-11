import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';

class AnimatedTransactionTile extends StatelessWidget {
  final Map<String, dynamic> transaction;
  final int index;
  final VoidCallback onTap;
  final String? accountCurrency;

  const AnimatedTransactionTile({
    super.key,
    required this.transaction,
    required this.index,
    required this.onTap,
    this.accountCurrency,
  });

  String _format(num amount, String curr) {
    final sym = curr.toUpperCase() == 'PEN' ? 'S/' : '\$';
    return '$sym ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  @override
  Widget build(BuildContext context) {
    final isIncome =
        transaction['type'] == 'INCOME' ||
        transaction['type'] == 'REIMBURSEMENT';
    final isTransfer = transaction['transferId'] != null;
    final displayCurrency = isTransfer
        ? accountCurrency ?? transaction['currency'] as String? ?? 'PEN'
        : transaction['currency'] as String? ?? 'PEN';
    final displayAmount = isTransfer
        ? transaction['accountAmount'] as num? ?? transaction['amount'] as num
        : transaction['amount'] as num;
    final isHome =
        transaction['isHousehold'] == true || transaction['isHousehold'] == 1;
    final isHouseholdShared =
        transaction['isHouseholdShared'] == true ||
        transaction['isHouseholdShared'] == 1;
    final linkedReimbursement =
        transaction['linkedReimbursement'] as Map<String, dynamic>?;
    final reimbursementAmount =
        (linkedReimbursement?['amount'] as num?)?.toDouble() ?? 0;
    final reimbursementPaid =
        (linkedReimbursement?['paidAmount'] as num?)?.toDouble() ?? 0;
    final reimbursementRemaining = (reimbursementAmount - reimbursementPaid)
        .clamp(0, reimbursementAmount);
    final reimbursementLabel = reimbursementRemaining <= 0.005
        ? 'Reembolsado'
        : reimbursementPaid > 0
        ? 'Parcial'
        : 'Por cobrar';
    final color = isIncome ? AppColors.pastelMint : AppColors.pastelCoral;

    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 300 + (index * 60)),
      tween: Tween(begin: 0.0, end: 1.0),
      curve: Curves.easeOutQuad,
      builder: (context, value, child) {
        return Transform.translate(
          offset: Offset(40 * (1 - value), 0),
          child: Opacity(opacity: value, child: child),
        );
      },
      child: Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: color.withOpacity(0.18),
                  child: Icon(
                    isIncome ? Icons.arrow_downward : Icons.arrow_upward,
                    color: color,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            transaction['category'] ?? 'General',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          if (isHome) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.pastelLavender.withOpacity(
                                  0.2,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'Hogar',
                                style: TextStyle(
                                  color: AppColors.pastelLavender,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                          if (isHome && isHouseholdShared) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.pastelMint.withValues(
                                  alpha: 0.2,
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'Dividido',
                                style: TextStyle(
                                  color: AppColors.pastelMint,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                          if (linkedReimbursement != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.pastelMint.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                reimbursementLabel,
                                style: TextStyle(
                                  color: AppColors.pastelMint,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${transaction['description'] ?? ''} • ${transaction['paidBy']}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${isIncome ? '+' : '-'}${_format(displayAmount, displayCurrency)}',
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      transaction['date'],
                      style: const TextStyle(fontSize: 10, color: Colors.grey),
                    ),
                  ],
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, color: Colors.grey, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

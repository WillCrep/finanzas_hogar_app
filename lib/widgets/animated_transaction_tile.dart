import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';
import 'category_icon.dart';

class AnimatedTransactionTile extends StatelessWidget {
  final Map<String, dynamic> transaction;
  final Map<String, dynamic>? categoryDetails;
  final int index;
  final VoidCallback? onTap;
  final String? accountCurrency;
  final Map<int, String>? accountCurrencies;

  const AnimatedTransactionTile({
    super.key,
    required this.transaction,
    required this.index,
    required this.onTap,
    this.categoryDetails,
    this.accountCurrency,
    this.accountCurrencies,
  });

  String _format(num amount, String curr) {
    final sym = switch (curr.toUpperCase()) {
      'PEN' => 'S/',
      'EUR' => '€',
      _ => '\$',
    };
    return '$sym ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  Widget _badge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.bold),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isIncome =
        transaction['type'] == 'INCOME' ||
        transaction['type'] == 'REIMBURSEMENT';
    final isCardPayment =
        transaction['transactionMethod'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Abono de tarjeta';
    final isTransfer = !isCardPayment && transaction['transferId'] != null;
    final iconCategory = isCardPayment
        ? {'name': 'Pago de tarjeta'}
        : isTransfer
        ? {'name': 'Transferencia entre cuentas'}
        : categoryDetails ?? {'name': transaction['category']?.toString()};
    final displayAccountCurrency =
        accountCurrency ?? accountCurrencies?[transaction['accountId']];
    final currency = isTransfer || isCardPayment
        ? displayAccountCurrency ?? transaction['currency'] as String? ?? 'PEN'
        : transaction['currency'] as String? ?? 'PEN';
    final amount = isTransfer || isCardPayment
        ? transaction['accountAmount'] as num? ?? transaction['amount'] as num
        : transaction['amount'] as num;
    final color = isCardPayment
        ? AppColors.pastelHoney
        : isTransfer
        ? AppColors.pastelLavender
        : isIncome
        ? AppColors.pastelMint
        : AppColors.pastelCoral;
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
    final dateText = transaction['date'] as String? ?? '';
    final date = DateTime.tryParse(dateText);
    final time = date == null || !RegExp(r'[T ]').hasMatch(dateText)
        ? null
        : DateFormat('HH:mm').format(date);
    final categoryName = transaction['category']?.toString() ?? 'General';
    final title =
        transaction['description']?.toString().trim().isNotEmpty == true
        ? transaction['description'].toString()
        : transaction['storeName']?.toString().trim().isNotEmpty == true
        ? transaction['storeName'].toString()
        : categoryName;

    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 220 + (index.clamp(0, 3).toInt() * 40)),
      tween: Tween(begin: 0.0, end: 1.0),
      curve: Curves.easeOutQuad,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(12 * (1 - value), 0),
          child: child,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 3,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: Center(
                            child: buildCategoryIcon(
                              iconCategory,
                              size: 12,
                              color: color,
                            ),
                          ),
                        ),
                        Text(
                          time == null ? categoryName : '$categoryName - $time',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.grey,
                          ),
                        ),
                        if (isTransfer)
                          _badge('Transferencia', AppColors.pastelLavender),
                        if (isCardPayment)
                          _badge('Pago de tarjeta', AppColors.pastelHoney),
                        if (isHome) _badge('Hogar', AppColors.pastelLavender),
                        if (isHome && isHouseholdShared)
                          _badge('Dividido', AppColors.pastelMint),
                        if (linkedReimbursement != null)
                          _badge(reimbursementLabel, AppColors.pastelMint),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${isIncome ? '+' : '-'}${_format(amount, currency)}',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  if (!isTransfer &&
                      !isCardPayment &&
                      displayAccountCurrency != null &&
                      currency != displayAccountCurrency &&
                      transaction['accountAmount'] is num)
                    Text(
                      'Cuenta: ${_format(transaction['accountAmount'] as num, displayAccountCurrency)}',
                      style: const TextStyle(fontSize: 9, color: Colors.grey),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

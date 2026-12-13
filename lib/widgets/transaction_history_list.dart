import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';
import 'animated_transaction_tile.dart';

class TransactionHistoryList extends StatelessWidget {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> categories;
  final Map<int, String>? accountCurrencies;
  final String? accountCurrency;
  final int? transactionLimit;
  final VoidCallback? onLoadMore;
  final bool scrollable;
  final bool shrinkWrap;
  final ScrollPhysics? physics;
  final void Function(Map<String, dynamic>)? onTransactionTap;

  const TransactionHistoryList({
    super.key,
    required this.transactions,
    required this.categories,
    this.accountCurrencies,
    this.accountCurrency,
    this.transactionLimit,
    this.onLoadMore,
    this.scrollable = false,
    this.shrinkWrap = true,
    this.physics,
    this.onTransactionTap,
  });

  List<Map<String, dynamic>> _sortedTransactions() {
    final sorted = List<Map<String, dynamic>>.of(transactions);
    sorted.sort((first, second) {
      final firstDate = DateTime.tryParse(first['date'] as String? ?? '');
      final secondDate = DateTime.tryParse(second['date'] as String? ?? '');
      if (firstDate == null && secondDate != null) return 1;
      if (secondDate == null && firstDate != null) return -1;
      if (firstDate != null && secondDate != null) {
        final dateOrder = secondDate.compareTo(firstDate);
        if (dateOrder != 0) return dateOrder;
      }
      final firstId = (first['id'] as num?)?.toInt() ?? 0;
      final secondId = (second['id'] as num?)?.toInt() ?? 0;
      return secondId.compareTo(firstId);
    });
    return sorted;
  }

  Map<String, dynamic>? _categoryFor(Map<String, dynamic> transaction) {
    final categoryId = transaction['categoryId'];
    for (final category in categories) {
      if (categoryId != null && category['id'] == categoryId) return category;
    }
    for (final category in categories) {
      if (category['name'] == transaction['category'] &&
          (category['type'] == transaction['type'] ||
              transaction['type'] == 'REIMBURSEMENT')) {
        return category;
      }
    }
    return null;
  }

  List<Widget> _buildSections(List<Map<String, dynamic>> visible) {
    final months = <_HistoryMonth>[];
    for (final transaction in visible) {
      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      final monthKey = date == null
          ? 'unknown'
          : '${date.year}-${date.month.toString().padLeft(2, '0')}';
      if (months.isEmpty || months.last.key != monthKey) {
        months.add(_HistoryMonth(key: monthKey, date: date));
      }
      final month = months.last;
      final dayKey = date == null
          ? 'unknown'
          : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      if (month.days.isEmpty || month.days.last.key != dayKey) {
        month.days.add(_HistoryDay(key: dayKey, date: date));
      }
      final day = month.days.last;
      day.transactions.add(transaction);
    }

    return months
        .map(
          (month) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(5, 10, 5, 4),
                  child: Text(
                    month.date == null
                        ? 'SIN FECHA'
                        : DateFormat(
                            'MMMM yyyy',
                            'es_PE',
                          ).format(month.date!).toUpperCase(),
                    style: const TextStyle(
                      color: AppColors.pastelSage,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: [
                        for (
                          var dayIndex = 0;
                          dayIndex < month.days.length;
                          dayIndex++
                        ) ...[
                          if (dayIndex > 0)
                            const Divider(height: 1, indent: 12, endIndent: 12),
                          Builder(
                            builder: (context) {
                              final day = month.days[dayIndex];
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 6,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 32,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            day.date == null
                                                ? '—'
                                                : DateFormat(
                                                    'dd',
                                                  ).format(day.date!),
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          Text(
                                            day.date == null
                                                ? ''
                                                : DateFormat('EEE', 'es_PE')
                                                      .format(day.date!)
                                                      .toUpperCase(),
                                            style: const TextStyle(
                                              color: Colors.grey,
                                              fontSize: 8,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        children: [
                                          for (
                                            var index = 0;
                                            index < day.transactions.length;
                                            index++
                                          )
                                            Builder(
                                              builder: (context) {
                                                final transaction =
                                                    day.transactions[index];
                                                return AnimatedTransactionTile(
                                                  transaction: transaction,
                                                  categoryDetails: _categoryFor(
                                                    transaction,
                                                  ),
                                                  accountCurrency:
                                                      accountCurrency,
                                                  accountCurrencies:
                                                      accountCurrencies,
                                                  index: index,
                                                  onTap:
                                                      onTransactionTap == null
                                                      ? null
                                                      : () => onTransactionTap!(
                                                          transaction,
                                                        ),
                                                );
                                              },
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final sorted = _sortedTransactions();
    final visible = transactionLimit == null
        ? sorted
        : sorted.take(transactionLimit!).toList();
    final sections = _buildSections(visible);
    final hasMore =
        transactionLimit != null &&
        sorted.length > transactionLimit! &&
        onLoadMore != null;

    if (!scrollable) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...sections,
          if (hasMore)
            TextButton(
              onPressed: onLoadMore,
              child: const Text('Cargar más movimientos'),
            ),
        ],
      );
    }

    return ListView(
      shrinkWrap: shrinkWrap,
      physics: physics,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        ...sections,
        if (hasMore)
          Center(
            child: TextButton(
              onPressed: onLoadMore,
              child: const Text('Cargar 30 movimientos más'),
            ),
          ),
      ],
    );
  }
}

class _HistoryMonth {
  final String key;
  final DateTime? date;
  final List<_HistoryDay> days = [];

  _HistoryMonth({required this.key, required this.date});
}

class _HistoryDay {
  final String key;
  final DateTime? date;
  final List<Map<String, dynamic>> transactions = [];

  _HistoryDay({required this.key, required this.date});
}

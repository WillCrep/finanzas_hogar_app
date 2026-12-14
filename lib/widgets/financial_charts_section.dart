import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/financial_chart_data.dart';
import '../theme/app_theme.dart';

class FinancialChartsSection extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> accounts;
  final String? selectedCurrency;
  final ValueChanged<String>? onCurrencyChanged;
  final bool showCurrencySelector;

  const FinancialChartsSection({
    super.key,
    required this.transactions,
    required this.accounts,
    this.selectedCurrency,
    this.onCurrencyChanged,
    this.showCurrencySelector = true,
  });

  @override
  State<FinancialChartsSection> createState() => _FinancialChartsSectionState();
}

class _FinancialChartsSectionState extends State<FinancialChartsSection> {
  static const _categoryColors = [
    AppColors.pastelSage,
    AppColors.pastelLavender,
    AppColors.pastelHoney,
    AppColors.pastelSky,
    AppColors.pastelCoral,
    Color(0xFF82A0BC),
  ];

  String? _currency;
  int _categoryMonthOffset = 0;
  int? _selectedCategoryIndex;

  DateTime get _categoryMonth {
    final now = DateTime.now();
    return DateTime(now.year, now.month - _categoryMonthOffset, 1);
  }

  String _formatCurrency(num value, {bool compact = false}) {
    final symbol = switch (_currency) {
      'PEN' => 'S/',
      'EUR' => '€',
      _ => '\$',
    };
    if (compact) {
      final amount = value.abs() >= 1000000
          ? '${(value / 1000000).toStringAsFixed(1)} M'
          : value.abs() >= 1000
          ? '${(value / 1000).toStringAsFixed(1)} k'
          : value.toStringAsFixed(0);
      return '$symbol$amount';
    }
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(value)}';
  }

  @override
  Widget build(BuildContext context) {
    final currencies = FinancialChartData.availableCurrencies(
      transactions: widget.transactions,
      accounts: widget.accounts,
    ).toList()..sort();
    final preferredCurrency = widget.selectedCurrency ?? _currency;
    final currency = currencies.contains(preferredCurrency)
        ? preferredCurrency!
        : currencies.contains('PEN')
        ? 'PEN'
        : currencies.firstOrNull ?? 'PEN';
    _currency = currency;

    final now = DateTime.now();
    final months = List.generate(
      6,
      (index) => DateTime(now.year, now.month - 5 + index, 1),
    );
    final monthlyTotals = FinancialChartData.monthlyTotals(
      transactions: widget.transactions,
      accounts: widget.accounts,
      currency: currency,
      months: months,
    );
    final categoryTotals = FinancialChartData.expenseTotalsByCategory(
      transactions: widget.transactions,
      accounts: widget.accounts,
      currency: currency,
      month: _categoryMonth,
    );
    final hasTransactions = monthlyTotals.any(
      (month) => month.income > 0 || month.expense > 0,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Tu dinero, en perspectiva',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            if (widget.showCurrencySelector && currencies.length > 1)
              DropdownButton<String>(
                value: currency,
                underline: const SizedBox.shrink(),
                items: currencies
                    .map(
                      (value) =>
                          DropdownMenuItem(value: value, child: Text(value)),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _currency = value);
                  widget.onCurrencyChanged?.call(value);
                },
              )
            else if (widget.showCurrencySelector)
              Text(
                currency,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _buildTrendCard(context, monthlyTotals, hasTransactions),
        const SizedBox(height: 12),
        _buildCategoriesCard(context, categoryTotals),
      ],
    );
  }

  Widget _buildTrendCard(
    BuildContext context,
    List<MonthlyFinancialTotal> totals,
    bool hasTransactions,
  ) {
    final textColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final maxValue = totals.fold<double>(
      0,
      (maximum, month) =>
          math.max(maximum, math.max(month.income, month.expense)),
    );
    final maxY = maxValue == 0 ? 1.0 : maxValue * 1.2;
    final interval = maxY / 3;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ingresos y gastos',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              'Últimos 6 meses',
              style: TextStyle(color: textColor, fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (hasTransactions)
              SizedBox(
                height: 190,
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: 5,
                    minY: 0,
                    maxY: maxY,
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: interval,
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: Theme.of(
                          context,
                        ).dividerColor.withValues(alpha: 0.35),
                        strokeWidth: 1,
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 48,
                          interval: interval,
                          getTitlesWidget: (value, _) => Text(
                            _formatCurrency(value, compact: true),
                            style: TextStyle(fontSize: 9, color: textColor),
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          interval: 1,
                          getTitlesWidget: (value, _) {
                            final index = value.toInt();
                            if (index < 0 || index >= totals.length) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 7),
                              child: Text(
                                _monthLabel(totals[index].month.month),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: textColor,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipColor: (_) =>
                            Theme.of(context).colorScheme.inverseSurface,
                        getTooltipItems: (spots) => spots.map((spot) {
                          final month = totals[spot.x.toInt()];
                          final isIncome = spot.barIndex == 0;
                          return LineTooltipItem(
                            '${_monthLabel(month.month.month)} • '
                            '${isIncome ? 'Ingresos' : 'Gastos'}\n'
                            '${_formatCurrency(spot.y)}',
                            TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onInverseSurface,
                              fontWeight: FontWeight.w600,
                              fontSize: 11,
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    lineBarsData: [
                      _lineData(
                        totals,
                        (month) => month.income,
                        AppColors.pastelMint,
                      ),
                      _lineData(
                        totals,
                        (month) => month.expense,
                        AppColors.pastelCoral,
                      ),
                    ],
                  ),
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                ),
              )
            else
              const _ChartEmptyState(
                icon: Icons.show_chart_rounded,
                message: 'Registra movimientos para ver tu tendencia.',
              ),
            const SizedBox(height: 12),
            const Wrap(
              spacing: 18,
              children: [
                _ChartLegend(color: AppColors.pastelMint, label: 'Ingresos'),
                _ChartLegend(color: AppColors.pastelCoral, label: 'Gastos'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  LineChartBarData _lineData(
    List<MonthlyFinancialTotal> totals,
    double Function(MonthlyFinancialTotal) value,
    Color color,
  ) {
    return LineChartBarData(
      spots: [
        for (var index = 0; index < totals.length; index++)
          FlSpot(index.toDouble(), value(totals[index])),
      ],
      isCurved: true,
      curveSmoothness: 0.25,
      color: color,
      barWidth: 3,
      dotData: const FlDotData(show: true),
      belowBarData: BarAreaData(
        show: true,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.20),
            color.withValues(alpha: 0.01),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoriesCard(
    BuildContext context,
    List<CategoryExpenseTotal> totals,
  ) {
    final monthTotal = totals.fold<double>(
      0,
      (sum, category) => sum + category.amount,
    );
    final displayTotals = _topCategories(totals);
    final selectedIndex = displayTotals.isEmpty
        ? 0
        : (_selectedCategoryIndex ?? 0)
              .clamp(0, displayTotals.length - 1)
              .toInt();
    final selected = displayTotals.isEmpty
        ? null
        : displayTotals[selectedIndex];
    final textColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Gastos por categoría',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                ChoiceChip(
                  label: Text(
                    _categoryMonthOffset == 0 ? 'Este mes' : 'Mes anterior',
                  ),
                  selected: true,
                  onSelected: (_) => setState(() {
                    _categoryMonthOffset = (_categoryMonthOffset + 1) % 2;
                    _selectedCategoryIndex = null;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (displayTotals.isEmpty)
              const _ChartEmptyState(
                icon: Icons.pie_chart_outline_rounded,
                message: 'Aún no hay gastos en este periodo.',
              )
            else ...[
              SizedBox(
                height: 190,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        sectionsSpace: 3,
                        centerSpaceRadius: 44,
                        sections: [
                          for (
                            var index = 0;
                            index < displayTotals.length;
                            index++
                          )
                            PieChartSectionData(
                              value: displayTotals[index].amount,
                              color:
                                  _categoryColors[index %
                                      _categoryColors.length],
                              radius: index == selectedIndex ? 55 : 45,
                              showTitle: false,
                              cornerRadius: 5,
                            ),
                        ],
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            final index =
                                response?.touchedSection?.touchedSectionIndex;
                            if (event.isInterestedForInteractions &&
                                index != null &&
                                index >= 0 &&
                                index < displayTotals.length &&
                                index != _selectedCategoryIndex) {
                              setState(() => _selectedCategoryIndex = index);
                            }
                          },
                        ),
                      ),
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                    ),
                    if (selected != null)
                      IgnorePointer(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              selected.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: textColor),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatCurrency(selected.amount),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (var index = 0; index < displayTotals.length; index++)
                InkWell(
                  onTap: () => setState(() => _selectedCategoryIndex = index),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color:
                                _categoryColors[index % _categoryColors.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            displayTotals[index].category,
                            style: TextStyle(
                              color: textColor,
                              fontSize: 12,
                              fontWeight: index == selectedIndex
                                  ? FontWeight.w700
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        Text(
                          '${(displayTotals[index].amount / monthTotal * 100).round()}%',
                          style: TextStyle(color: textColor, fontSize: 11),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          _formatCurrency(displayTotals[index].amount),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  List<CategoryExpenseTotal> _topCategories(List<CategoryExpenseTotal> totals) {
    if (totals.length <= 6) return totals;
    final top = totals.take(5).toList();
    final otherTotal = totals
        .skip(5)
        .fold<double>(0, (sum, category) => sum + category.amount);
    return [
      ...top,
      CategoryExpenseTotal(category: 'Otros', amount: otherTotal),
    ];
  }

  String _monthLabel(int month) => const [
    'Ene',
    'Feb',
    'Mar',
    'Abr',
    'May',
    'Jun',
    'Jul',
    'Ago',
    'Sep',
    'Oct',
    'Nov',
    'Dic',
  ][month - 1];
}

class _ChartLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _ChartLegend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}

class _ChartEmptyState extends StatelessWidget {
  final IconData icon;
  final String message;

  const _ChartEmptyState({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 150,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: AppColors.pastelSage),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

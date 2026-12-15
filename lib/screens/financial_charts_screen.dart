import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/financial_chart_data.dart';
import '../theme/app_theme.dart';
import '../widgets/asset_analytics_section.dart';
import '../widgets/financial_charts_section.dart';

enum _ChartsView { cashFlow, assets }

class FinancialChartsScreen extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> assets;
  final List<Map<String, dynamic>> assetLocations;
  final String initialSection;
  final String? initialCategory;
  final int? initialLocationId;

  const FinancialChartsScreen({
    super.key,
    required this.transactions,
    required this.accounts,
    this.assets = const [],
    this.assetLocations = const [],
    this.initialSection = 'CASHFLOW',
    this.initialCategory,
    this.initialLocationId,
  });

  @override
  State<FinancialChartsScreen> createState() => _FinancialChartsScreenState();
}

class _FinancialChartsScreenState extends State<FinancialChartsScreen> {
  String? _currency;
  bool _showProjection = true;
  late _ChartsView _selectedView;

  @override
  void initState() {
    super.initState();
    _selectedView = widget.initialSection == 'ASSETS'
        ? _ChartsView.assets
        : _ChartsView.cashFlow;
  }

  String _formatCurrency(num value, {bool compact = false}) {
    final symbol = switch (_currency) {
      'PEN' => 'S/',
      'USD' => 'USD',
      'EUR' => '€',
      final currency => currency ?? 'PEN',
    };
    if (compact) {
      final amount = value.abs() >= 1000000
          ? '${(value / 1000000).toStringAsFixed(1)} M'
          : value.abs() >= 1000
          ? '${(value / 1000).toStringAsFixed(1)} k'
          : value.toStringAsFixed(0);
      return '$symbol $amount';
    }
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(value)}';
  }

  @override
  Widget build(BuildContext context) {
    final currencies = FinancialChartData.availableCurrencies(
      transactions: widget.transactions,
      accounts: widget.accounts,
    ).toList()..sort();
    final currency = currencies.contains(_currency)
        ? _currency!
        : currencies.contains('PEN')
        ? 'PEN'
        : currencies.firstOrNull ?? 'PEN';
    _currency = currency;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_ChartsView>(
              segments: const [
                ButtonSegment(
                  value: _ChartsView.cashFlow,
                  label: Text('Flujo'),
                  icon: Icon(Icons.swap_vert_rounded),
                ),
                ButtonSegment(
                  value: _ChartsView.assets,
                  label: Text('Patrimonio'),
                  icon: Icon(Icons.account_balance_wallet_outlined),
                ),
              ],
              selected: {_selectedView},
              showSelectedIcon: false,
              onSelectionChanged: (selection) =>
                  setState(() => _selectedView = selection.first),
            ),
          ),
        ),
        Expanded(
          child: _selectedView == _ChartsView.assets
              ? AssetAnalyticsSection(
                  assets: widget.assets,
                  locations: widget.assetLocations,
                  initialCategory: widget.initialCategory,
                  initialLocationId: widget.initialLocationId,
                )
              : _buildCashFlowDashboard(currencies, currency),
        ),
      ],
    );
  }

  Widget _buildCashFlowDashboard(List<String> currencies, String currency) {
    final now = DateTime.now();
    final pace = FinancialChartData.expensePace(
      transactions: widget.transactions,
      accounts: widget.accounts,
      currency: currency,
      month: DateTime(now.year, now.month),
      asOf: now,
    );
    final colorScheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Este mes',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    DateFormat('MMMM yyyy', 'es_PE').format(now),
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            if (currencies.length > 1)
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
                  if (value != null) setState(() => _currency = value);
                },
              )
            else
              Text(
                currency,
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _ExpensePaceCard(
          pace: pace,
          currencyFormatter: _formatCurrency,
          showProjection: _showProjection,
          onProjectionChanged: (value) =>
              setState(() => _showProjection = value),
          hasExpenses: pace.spentToDate > 0,
        ),
        const SizedBox(height: 12),
        FinancialChartsSection(
          accounts: widget.accounts,
          transactions: widget.transactions,
          selectedCurrency: currency,
          showCurrencySelector: false,
        ),
      ],
    );
  }
}

class _ExpensePaceCard extends StatelessWidget {
  final ExpensePaceData pace;
  final String Function(num, {bool compact}) currencyFormatter;
  final bool showProjection;
  final ValueChanged<bool> onProjectionChanged;
  final bool hasExpenses;

  const _ExpensePaceCard({
    required this.pace,
    required this.currencyFormatter,
    required this.showProjection,
    required this.onProjectionChanged,
    required this.hasExpenses,
  });

  String _comparisonLabel() {
    if (pace.previousPeriodSpend <= 0) {
      return hasExpenses
          ? 'Sin base de comparación del mes anterior'
          : 'Sin gastos registrados hasta hoy';
    }
    final percentage =
        (pace.spentToDate - pace.previousPeriodSpend) /
        pace.previousPeriodSpend *
        100;
    final difference = percentage.abs().round();
    return '$difference% ${percentage > 0 ? 'más' : 'menos'} que el mismo '
        'periodo del mes anterior';
  }

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final hasComparison = pace.previousPeriodSpend > 0;
    final differenceIsPositive =
        hasComparison && pace.spentToDate > pace.previousPeriodSpend;
    final canProject = pace.canProject && hasExpenses;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ritmo de gasto',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              'Gasto acumulado al día ${pace.elapsedDays}',
              style: TextStyle(color: textColor, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              currencyFormatter(pace.spentToDate),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 25),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Icon(
                  !hasComparison
                      ? Icons.info_outline
                      : differenceIsPositive
                      ? Icons.trending_up
                      : Icons.trending_down,
                  size: 15,
                  color: !hasComparison
                      ? textColor
                      : differenceIsPositive
                      ? AppColors.pastelCoral
                      : AppColors.pastelSage,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    _comparisonLabel(),
                    style: TextStyle(color: textColor, fontSize: 11),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (hasExpenses)
              SizedBox(
                height: 190,
                child: _ExpensePaceChart(
                  pace: pace,
                  showProjection: showProjection && canProject,
                  currencyFormatter: currencyFormatter,
                ),
              )
            else
              const SizedBox(
                height: 150,
                child: Center(
                  child: Text(
                    'Tus gastos aparecerán aquí cuando registres movimientos.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            const Divider(height: 20),
            Row(
              children: [
                Checkbox(
                  value: showProjection && canProject,
                  onChanged: canProject
                      ? (value) => onProjectionChanged(value ?? false)
                      : null,
                  visualDensity: VisualDensity.compact,
                  activeColor: AppColors.pastelCoral,
                ),
                const Expanded(
                  child: Text(
                    'Mostrar proyección al cierre',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                Flexible(
                  child: Text(
                    canProject
                        ? currencyFormatter(pace.projectedTotal)
                        : 'Pendiente',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: canProject ? AppColors.pastelCoral : textColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            if (canProject)
              Padding(
                padding: const EdgeInsets.only(left: 40, top: 2),
                child: Text(
                  'Estimación lineal basada en el gasto diario promedio.',
                  style: TextStyle(color: textColor, fontSize: 10),
                ),
              ),
            if (!canProject)
              Padding(
                padding: const EdgeInsets.only(left: 40, top: 2),
                child: Text(
                  'La proyección se habilita tras 3 días con gastos registrados.',
                  style: TextStyle(color: textColor, fontSize: 10),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ExpensePaceChart extends StatelessWidget {
  final ExpensePaceData pace;
  final bool showProjection;
  final String Function(num, {bool compact}) currencyFormatter;

  const _ExpensePaceChart({
    required this.pace,
    required this.showProjection,
    required this.currencyFormatter,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final maxValue = showProjection
        ? math.max(pace.spentToDate, pace.projectedTotal)
        : pace.spentToDate;
    final maxY = maxValue == 0 ? 1.0 : maxValue * 1.2;
    final interval = maxY / 3;
    final actualSpots = pace.dailyTotals
        .map((point) => FlSpot(point.day.toDouble(), point.cumulativeExpense))
        .toList();
    final labelDays = {
      1,
      (pace.daysInMonth / 2).round(),
      pace.daysInMonth,
      pace.elapsedDays,
    };

    return LineChart(
      LineChartData(
        minX: 1,
        maxX: pace.daysInMonth.toDouble(),
        minY: 0,
        maxY: maxY,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: interval,
          getDrawingHorizontalLine: (_) => FlLine(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.35),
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
              reservedSize: 50,
              interval: interval,
              getTitlesWidget: (value, _) => Text(
                currencyFormatter(value, compact: true),
                style: TextStyle(fontSize: 9, color: textColor),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (value, _) {
                final day = value.round();
                if (!labelDays.contains(day) || (value - day).abs() > 0.01) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(
                    '$day',
                    style: TextStyle(fontSize: 10, color: textColor),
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
              return LineTooltipItem(
                'Día ${spot.x.round()}\n${currencyFormatter(spot.y)}',
                TextStyle(
                  color: Theme.of(context).colorScheme.onInverseSurface,
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                ),
              );
            }).toList(),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: actualSpots,
            isCurved: false,
            color: AppColors.pastelCoral,
            barWidth: 2.5,
            dotData: const FlDotData(show: true),
            belowBarData: BarAreaData(
              show: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppColors.pastelCoral.withValues(alpha: 0.20),
                  AppColors.pastelCoral.withValues(alpha: 0.01),
                ],
              ),
            ),
          ),
          if (showProjection)
            LineChartBarData(
              spots: [
                FlSpot(pace.elapsedDays.toDouble(), pace.spentToDate),
                FlSpot(pace.daysInMonth.toDouble(), pace.projectedTotal),
              ],
              isCurved: false,
              color: AppColors.pastelCoral,
              barWidth: 2,
              dashArray: [5, 4],
              dotData: const FlDotData(show: true),
            ),
        ],
      ),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }
}

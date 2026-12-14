import 'dart:convert';

class AiAssistantReply {
  final String answer;
  final AiChartSpec? chart;

  const AiAssistantReply({required this.answer, this.chart});

  factory AiAssistantReply.parse(String content, Set<String> currencies) {
    final trimmed = content.trim();
    final unfenced = trimmed
        .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    final start = unfenced.indexOf('{');
    final end = unfenced.lastIndexOf('}');
    if (start < 0 || end <= start) {
      return AiAssistantReply(answer: trimmed);
    }

    try {
      final decoded = jsonDecode(unfenced.substring(start, end + 1));
      if (decoded is! Map<String, dynamic>) {
        return AiAssistantReply(answer: trimmed);
      }
      final answer = decoded['answer'];
      return AiAssistantReply(
        answer: answer is String && answer.trim().isNotEmpty
            ? answer.trim()
            : trimmed,
        chart: AiChartSpec.tryParse(decoded['chart'], currencies),
      );
    } on FormatException {
      return AiAssistantReply(answer: trimmed);
    }
  }
}

class AiChartSpec {
  final String title;
  final List<String> metrics;
  final String groupBy;
  final String period;
  final String currency;
  final String type;

  const AiChartSpec({
    required this.title,
    required this.metrics,
    required this.groupBy,
    required this.period,
    required this.currency,
    required this.type,
  });

  static AiChartSpec? tryParse(Object? value, Set<String> currencies) {
    if (value is! Map<String, dynamic>) return null;

    const metrics = {'expenses', 'income', 'net'};
    const groupings = {'month', 'category', 'merchant'};
    const chartTypes = {'line', 'bar', 'pie', 'table'};
    const periods = {
      'this_month',
      'last_3_months',
      'last_6_months',
      'all_time',
    };
    final groupBy = value['groupBy'];
    final period = value['period'];
    final rawMetrics = value['metrics'];
    final metricValues = rawMetrics == null
        ? [value['metric']]
        : rawMetrics is List
        ? rawMetrics
        : const [];
    if (metricValues.isEmpty ||
        metricValues.length > 3 ||
        metricValues.any(
          (metric) => metric is! String || !metrics.contains(metric),
        ) ||
        groupBy is! String ||
        !groupings.contains(groupBy) ||
        period is! String ||
        !periods.contains(period)) {
      return null;
    }
    final selectedMetrics = metricValues.cast<String>();
    if (selectedMetrics.toSet().length != selectedMetrics.length ||
        (selectedMetrics.contains('net') && groupBy != 'month')) {
      return null;
    }

    final requestedType = value['type'];
    final type = requestedType is String
        ? requestedType
        : groupBy == 'month'
        ? 'line'
        : 'bar';
    if (!chartTypes.contains(type) ||
        (type == 'line' && groupBy != 'month') ||
        (type == 'pie' &&
            (groupBy == 'month' ||
                selectedMetrics.length != 1 ||
                selectedMetrics.single == 'net'))) {
      return null;
    }

    final requestedCurrency = value['currency'];
    if (requestedCurrency is String &&
        !currencies.contains(requestedCurrency)) {
      return null;
    }
    final currency =
        requestedCurrency is String && currencies.contains(requestedCurrency)
        ? requestedCurrency
        : currencies.contains('PEN')
        ? 'PEN'
        : currencies.firstOrNull;
    if (currency == null) return null;

    final title = value['title'];
    return AiChartSpec(
      title: title is String && title.trim().isNotEmpty
          ? title.trim().substring(0, title.trim().length.clamp(0, 80))
          : 'Resumen financiero',
      metrics: List.unmodifiable(selectedMetrics),
      groupBy: groupBy,
      period: period,
      type: type,
      currency: currency,
    );
  }
}

class AiChartPoint {
  final String label;
  final Map<String, double> values;

  const AiChartPoint({required this.label, required this.values});

  double get value => values.values.firstOrNull ?? 0;
}

class AiChartData {
  static List<AiChartPoint> calculate({
    required AiChartSpec spec,
    required List<Map<String, dynamic>> transactions,
    required List<Map<String, dynamic>> accounts,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final currenciesByAccount = {
      for (final account in accounts)
        account['id']: account['currency'] as String? ?? 'PEN',
    };
    final start = switch (spec.period) {
      'this_month' => DateTime(reference.year, reference.month),
      'last_3_months' => DateTime(reference.year, reference.month - 2),
      'last_6_months' => DateTime(reference.year, reference.month - 5),
      _ => null,
    };
    final totals = <String, Map<String, double>>{};

    for (final transaction in transactions) {
      final type = transaction['type'];
      if (transaction['transactionMethod'] == 'Pago de tarjeta' ||
          transaction['category'] == 'Pago de tarjeta' ||
          transaction['category'] == 'Abono de tarjeta' ||
          transaction['transferId'] != null ||
          type == 'TRANSFER' ||
          (type != 'INCOME' && type != 'EXPENSE')) {
        continue;
      }
      final currency =
          currenciesByAccount[transaction['accountId']] ??
          transaction['currency'] as String? ??
          'PEN';
      if (currency != spec.currency) continue;

      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      if (date == null ||
          date.isAfter(reference) ||
          (start != null && date.isBefore(start))) {
        continue;
      }

      final amount =
          ((transaction['accountAmount'] as num?) ??
                  (transaction['amount'] as num?) ??
                  0)
              .toDouble();
      final contributes = type == 'INCOME'
          ? spec.metrics.contains('income') || spec.metrics.contains('net')
          : spec.metrics.contains('expenses') || spec.metrics.contains('net');
      if (!contributes) continue;

      final key = switch (spec.groupBy) {
        'month' => '${date.year}-${date.month.toString().padLeft(2, '0')}',
        'merchant' =>
          (transaction['storeName'] as String?)?.trim().isNotEmpty == true
              ? (transaction['storeName'] as String).trim()
              : 'Sin comercio',
        _ =>
          (transaction['category'] as String?)?.trim().isNotEmpty == true
              ? (transaction['category'] as String).trim()
              : 'Sin categoría',
      };
      final values = totals.putIfAbsent(
        key,
        () => {for (final metric in spec.metrics) metric: 0},
      );
      if (type == 'INCOME') {
        if (spec.metrics.contains('income')) {
          values['income'] = values['income']! + amount;
        }
        if (spec.metrics.contains('net')) {
          values['net'] = values['net']! + amount;
        }
      } else {
        if (spec.metrics.contains('expenses')) {
          values['expenses'] = values['expenses']! + amount;
        }
        if (spec.metrics.contains('net')) {
          values['net'] = values['net']! - amount;
        }
      }
    }

    final points = totals.entries
        .map((entry) => AiChartPoint(label: entry.key, values: entry.value))
        .toList();
    if (spec.groupBy == 'month') {
      points.sort((a, b) => a.label.compareTo(b.label));
    } else {
      double weight(AiChartPoint point) => spec.metrics.fold(
        0,
        (total, metric) => total + point.values[metric]!.abs(),
      );
      points.sort((a, b) => weight(b).compareTo(weight(a)));
      final visibleCount = spec.type == 'table' ? 20 : 6;
      if (points.length > visibleCount) {
        final rest = {
          for (final metric in spec.metrics)
            metric: points
                .skip(visibleCount)
                .fold<double>(0, (sum, point) => sum + point.values[metric]!),
        };
        return [
          ...points.take(visibleCount),
          AiChartPoint(label: 'Otros', values: rest),
        ];
      }
    }
    return points;
  }
}

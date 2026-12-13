import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:intl/intl.dart';

import '../services/ai_assistant_models.dart';
import '../services/ai_financial_assistant_service.dart';
import '../theme/app_theme.dart';

class AiAssistantScreen extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> assets;
  final List<Map<String, dynamic>> subscriptions;
  final List<Map<String, dynamic>> savingsGoals;
  final List<Map<String, dynamic>> debts;
  final String scope;
  final VoidCallback onRevokeConsent;

  const AiAssistantScreen({
    super.key,
    required this.transactions,
    required this.accounts,
    required this.assets,
    required this.subscriptions,
    required this.savingsGoals,
    required this.debts,
    required this.scope,
    required this.onRevokeConsent,
  });

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final List<_AssistantEntry> _entries = [];
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send([String? suggestion]) async {
    final question = (suggestion ?? _messageController.text).trim();
    if (question.isEmpty || _sending) return;

    final history = _entries
        .where((entry) => entry.reply != null || entry.isUser)
        .map(
          (entry) => {
            'role': entry.isUser ? 'user' : 'assistant',
            'content': entry.isUser ? entry.text : entry.reply!.answer,
          },
        )
        .toList();
    setState(() {
      _entries.add(_AssistantEntry.user(question));
      _sending = true;
      _error = null;
      _messageController.clear();
    });
    _scrollToBottom();

    try {
      final reply = await AiFinancialAssistantService.ask(
        question: question,
        history: history,
        transactions: widget.transactions,
        accounts: widget.accounts,
        assets: widget.assets,
        subscriptions: widget.subscriptions,
        savingsGoals: widget.savingsGoals,
        debts: widget.debts,
        scope: widget.scope,
      );
      if (!mounted) return;
      setState(() => _entries.add(_AssistantEntry.assistant(reply)));
      _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (_entries.isNotEmpty &&
            _entries.last.isUser &&
            _entries.last.text == question) {
          _entries.removeLast();
        }
        _error = error.toString().replaceFirst('Exception: ', '');
        _messageController.text = question;
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showPrivacyActions() async {
    final revoke = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Privacidad del asistente'),
        content: const Text(
          'El historial de esta conversación no se persiste en la app. '
          'Al consultar, se envían a través de tu API autenticada la pregunta '
          'y un contexto reducido (movimientos, saldos, nombres de pagos '
          'fijos/metas, bienes y deudas) al proveedor Groq. No se envían '
          'contraseñas, tokens, ubicaciones, descripciones de movimientos, '
          'identificadores ni nombres de miembros. Puedes revocar el permiso '
          'para futuras consultas; esto no puede retirar datos ya enviados. '
          'Consulta las políticas de Groq para conocer su tratamiento y '
          'retención de solicitudes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cerrar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Revocar permiso'),
          ),
        ],
      ),
    );
    if (revoke == true && mounted) widget.onRevokeConsent();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Asistente financiero'),
        actions: [
          IconButton(
            tooltip: 'Privacidad y consentimiento',
            onPressed: _showPrivacyActions,
            icon: const Icon(Icons.privacy_tip_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Material(
              color: AppColors.pastelSage.withValues(alpha: 0.12),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline, size: 17),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Los gráficos se calculan localmente. La consulta y '
                        'un resumen de tus finanzas se envían a Groq.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                itemCount: _entries.isEmpty ? 1 : _entries.length,
                itemBuilder: (context, index) {
                  if (_entries.isEmpty) return _buildWelcome();
                  final entry = _entries[index];
                  if (entry.isUser) return _buildUserMessage(entry.text);
                  return _buildAssistantMessage(entry.reply!);
                },
              ),
            ),
            if (_sending)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text('Analizando tus datos…'),
                  ],
                ),
              ),
            if (_error != null) _buildError(),
            _buildComposer(),
          ],
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const CircleAvatar(
          backgroundColor: AppColors.pastelSage,
          foregroundColor: Colors.white,
          child: Icon(Icons.auto_awesome),
        ),
        const SizedBox(height: 12),
        Text(
          '¿Qué quieres entender de tus finanzas?',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Puedo resumir tus movimientos, comparar métricas, revisar metas, '
          'pagos fijos y deudas, y preparar gráficos o tablas.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        for (final suggestion in const [
          'Compara mis ingresos y gastos de los últimos 3 meses en un gráfico.',
          '¿En qué categorías gasté más este mes? Muéstralo en un gráfico circular.',
          'Muestra en una tabla mis ingresos y gastos por mes de los últimos 6 meses.',
          '¿Cómo van mis metas de ahorro y pagos fijos?',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ActionChip(
              avatar: const Icon(Icons.auto_awesome_outlined, size: 17),
              label: Text(suggestion),
              onPressed: _sending ? null : () => _send(suggestion),
            ),
          ),
      ],
    );
  }

  Widget _buildUserMessage(String text) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: AppColors.pastelSage,
          borderRadius: BorderRadius.circular(
            18,
          ).copyWith(bottomRight: const Radius.circular(5)),
        ),
        child: Text(text, style: const TextStyle(color: Colors.white)),
      ),
    );
  }

  Widget _buildAssistantMessage(AiAssistantReply reply) {
    final points = reply.chart == null
        ? const <AiChartPoint>[]
        : AiChartData.calculate(
            spec: reply.chart!,
            transactions: widget.transactions,
            accounts: widget.accounts,
          );
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 620),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(
            18,
          ).copyWith(bottomLeft: const Radius.circular(5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MarkdownBody(
              data: reply.answer,
              selectable: true,
              styleSheet: MarkdownStyleSheet(
                p: Theme.of(context).textTheme.bodyMedium,
                strong: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
                em: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
                h1: Theme.of(context).textTheme.titleLarge,
                h2: Theme.of(context).textTheme.titleMedium,
                h3: Theme.of(context).textTheme.titleSmall,
                listBullet: Theme.of(context).textTheme.bodyMedium,
                blockquote: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                blockquoteDecoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
            if (reply.chart != null) ...[
              const SizedBox(height: 12),
              _buildChart(reply.chart!, points),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChart(AiChartSpec spec, List<AiChartPoint> points) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(spec.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(
            '${spec.metrics.map(_metricLabel).join(' vs ')} • ${spec.currency} • '
            '${_periodLabel(spec.period)} • datos calculados en el dispositivo',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (points.isEmpty ||
              (spec.type == 'pie' &&
                  !points.any(
                    (point) => point.values[spec.metrics.single]! > 0,
                  )))
            const SizedBox(
              height: 90,
              child: Center(
                child: Text('No hay valores para mostrar en este periodo.'),
              ),
            )
          else if (spec.type == 'table')
            _buildTable(points, spec)
          else if (spec.type == 'pie')
            _buildPieChart(points, spec)
          else if (spec.type == 'line')
            SizedBox(height: 220, child: _buildLineChart(points, spec))
          else
            SizedBox(height: 250, child: _buildBarChart(points, spec)),
        ],
      ),
    );
  }

  Widget _buildLineChart(List<AiChartPoint> points, AiChartSpec spec) {
    final values = [
      for (final point in points)
        for (final metric in spec.metrics) point.values[metric]!,
    ];
    final minValue = math.min(0.0, values.reduce(math.min));
    final maxValue = math.max(0.0, values.reduce(math.max));
    final padding = math.max((maxValue - minValue) * 0.15, 1.0);
    final minY = minValue - padding;
    final maxY = maxValue + padding;
    return LineChart(
      LineChartData(
        minX: 0,
        maxX: math.max(points.length - 1, 1).toDouble(),
        minY: minY,
        maxY: maxY,
        gridData: FlGridData(drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (value, _) {
                final index = value.toInt();
                if (index < 0 || index >= points.length) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _shortMonth(points[index].label),
                    style: const TextStyle(fontSize: 9),
                  ),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          for (
            var metricIndex = 0;
            metricIndex < spec.metrics.length;
            metricIndex++
          )
            LineChartBarData(
              spots: [
                for (var index = 0; index < points.length; index++)
                  FlSpot(
                    index.toDouble(),
                    points[index].values[spec.metrics[metricIndex]]!,
                  ),
              ],
              isCurved: true,
              color: _chartColors[metricIndex],
              barWidth: 3,
              dotData: const FlDotData(show: true),
            ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (spots) => spots.map((spot) {
              final point = points[spot.x.toInt()];
              return LineTooltipItem(
                '${_shortMonth(point.label)}\n'
                '${_metricLabel(spec.metrics[spot.barIndex])}: '
                '${_formatAmount(spot.y, spec.currency)}',
                const TextStyle(color: Colors.white, fontSize: 11),
              );
            }).toList(),
          ),
        ),
      ),
      duration: const Duration(milliseconds: 250),
    );
  }

  Widget _buildBarChart(List<AiChartPoint> points, AiChartSpec spec) {
    final values = [
      for (final point in points)
        for (final metric in spec.metrics) point.values[metric]!,
    ];
    final minValue = math.min(0.0, values.reduce(math.min));
    final maxValue = math.max(0.0, values.reduce(math.max));
    final padding = math.max((maxValue - minValue) * 0.15, 1.0);
    return BarChart(
      BarChartData(
        minY: minValue - padding,
        maxY: maxValue + padding,
        gridData: FlGridData(drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              getTitlesWidget: (value, _) {
                final index = value.toInt();
                if (index < 0 || index >= points.length) {
                  return const SizedBox.shrink();
                }
                final label = points[index].label;
                return Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(
                    label.length > 10 ? '${label.substring(0, 9)}…' : label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 9),
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var index = 0; index < points.length; index++)
            BarChartGroupData(
              x: index,
              barRods: [
                for (
                  var metricIndex = 0;
                  metricIndex < spec.metrics.length;
                  metricIndex++
                )
                  BarChartRodData(
                    toY: points[index].values[spec.metrics[metricIndex]]!,
                    color: _chartColors[metricIndex],
                    width: math.min(18, 110 / points.length),
                    borderRadius: BorderRadius.circular(4),
                  ),
              ],
            ),
        ],
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, rodIndex, rod, _) => BarTooltipItem(
              '${points[group.x].label}\n'
              '${_metricLabel(spec.metrics[rodIndex])}: '
              '${_formatAmount(rod.toY, spec.currency)}',
              const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ),
        ),
      ),
      duration: const Duration(milliseconds: 250),
    );
  }

  Widget _buildPieChart(List<AiChartPoint> points, AiChartSpec spec) {
    final metric = spec.metrics.single;
    final piePoints = points
        .where((point) => point.values[metric]! > 0)
        .toList();
    final total = piePoints.fold<double>(
      0,
      (sum, point) => sum + point.values[metric]!,
    );
    return Column(
      children: [
        SizedBox(
          height: 190,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 38,
                  sections: [
                    for (var index = 0; index < piePoints.length; index++)
                      PieChartSectionData(
                        value: piePoints[index].values[metric]!,
                        color: _chartColors[index % _chartColors.length],
                        radius: 54,
                        showTitle: false,
                      ),
                  ],
                ),
                duration: const Duration(milliseconds: 250),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _metricLabel(metric),
                    style: const TextStyle(fontSize: 11),
                  ),
                  Text(
                    _formatAmount(total, spec.currency),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        for (var index = 0; index < piePoints.length; index++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: _chartColors[index % _chartColors.length],
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(piePoints[index].label)),
                Text(
                  '${NumberFormat.percentPattern('es_PE').format(piePoints[index].values[metric]! / total)} '
                  '· ${_formatAmount(piePoints[index].values[metric]!, spec.currency)}',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTable(List<AiChartPoint> points, AiChartSpec spec) {
    final totals = {
      for (final metric in spec.metrics)
        metric: points.fold<double>(
          0,
          (sum, point) => sum + point.values[metric]!,
        ),
    };
    final rows = [...points, AiChartPoint(label: 'Total', values: totals)];
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            horizontalMargin: 8,
            columnSpacing: 18,
            headingRowHeight: 40,
            dataRowMinHeight: 38,
            dataRowMaxHeight: 48,
            columns: [
              DataColumn(label: Text(_groupLabel(spec.groupBy))),
              for (final metric in spec.metrics)
                DataColumn(numeric: true, label: Text(_metricLabel(metric))),
            ],
            rows: [
              for (final point in rows)
                DataRow(
                  cells: [
                    DataCell(
                      Text(
                        point.label,
                        style: point.label == 'Total'
                            ? const TextStyle(fontWeight: FontWeight.w700)
                            : null,
                      ),
                    ),
                    for (final metric in spec.metrics)
                      DataCell(
                        Text(
                          _formatAmount(point.values[metric]!, spec.currency),
                          style: point.label == 'Total'
                              ? const TextStyle(fontWeight: FontWeight.w700)
                              : null,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _groupLabel(String groupBy) => switch (groupBy) {
    'month' => 'Mes',
    'merchant' => 'Comercio',
    _ => 'Categoría',
  };

  static const _chartColors = [
    AppColors.pastelSage,
    AppColors.pastelCoral,
    AppColors.pastelLavender,
  ];

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _messageController,
              minLines: 1,
              maxLines: 5,
              maxLength: 3000,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(
                hintText: 'Pregunta sobre tus finanzas…',
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(22)),
                ),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: 'Enviar consulta',
            onPressed: _sending ? null : _send,
            icon: const Icon(Icons.send_rounded),
          ),
        ],
      ),
    );
  }

  String _formatAmount(double amount, String currency) {
    final symbol = switch (currency) {
      'PEN' => 'S/',
      'EUR' => '€',
      _ => '\$',
    };
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  String _shortMonth(String value) {
    final parts = value.split('-');
    if (parts.length != 2) return value;
    final month = int.tryParse(parts[1]);
    if (month == null || month < 1 || month > 12) return value;
    return const [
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

  String _metricLabel(String metric) => switch (metric) {
    'income' => 'Ingresos',
    'expenses' => 'Gastos',
    _ => 'Balance neto',
  };

  String _periodLabel(String period) => switch (period) {
    'this_month' => 'Este mes',
    'last_3_months' => 'Últimos 3 meses',
    'last_6_months' => 'Últimos 6 meses',
    _ => 'Todo el historial',
  };
}

class _AssistantEntry {
  final bool isUser;
  final String text;
  final AiAssistantReply? reply;

  const _AssistantEntry._({required this.isUser, this.text = '', this.reply});

  factory _AssistantEntry.user(String text) =>
      _AssistantEntry._(isUser: true, text: text);

  factory _AssistantEntry.assistant(AiAssistantReply reply) =>
      _AssistantEntry._(isUser: false, reply: reply);
}

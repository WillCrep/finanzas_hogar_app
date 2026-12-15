import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/asset_chart_data.dart';
import '../theme/app_theme.dart';

class AssetQuickOverviewCard extends StatelessWidget {
  final List<Map<String, dynamic>> assets;
  final VoidCallback onViewAnalysis;

  const AssetQuickOverviewCard({
    super.key,
    required this.assets,
    required this.onViewAnalysis,
  });

  String _formatMoney(num value) =>
      'S/ ${NumberFormat("#,##0.00", "es_PE").format(value)}';

  @override
  Widget build(BuildContext context) {
    final groups = AssetChartData.totalsByPrimaryCategory(
      assets,
      AssetValueBasis.estimated,
    ).where((group) => group.value > 0).toList();
    final total = AssetChartData.total(assets, AssetValueBasis.estimated);
    final colors = _assetChartColors;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Distribución por categoría principal',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: onViewAnalysis,
                  icon: const Icon(Icons.analytics_outlined, size: 18),
                  label: const Text('Ver análisis'),
                ),
              ],
            ),
            if (groups.isEmpty)
              Text(
                'Agrega valores estimados para ver la distribución.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            else
              ...groups.take(3).toList().asMap().entries.expand((entry) {
                final index = entry.key;
                final group = entry.value;
                return [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _formatMoney(group.value),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: total > 0 ? group.value / total : 0,
                      minHeight: 6,
                      color: colors[index % colors.length],
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                    ),
                  ),
                ];
              }),
            if (groups.length > 3)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '+ ${groups.length - 3} categorías más',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class AssetAnalyticsSection extends StatefulWidget {
  final List<Map<String, dynamic>> assets;
  final List<Map<String, dynamic>> locations;
  final String? initialCategory;
  final int? initialLocationId;

  const AssetAnalyticsSection({
    super.key,
    required this.assets,
    required this.locations,
    this.initialCategory,
    this.initialLocationId,
  });

  @override
  State<AssetAnalyticsSection> createState() => _AssetAnalyticsSectionState();
}

class _AssetAnalyticsSectionState extends State<AssetAnalyticsSection> {
  static const _allFilter = '__ALL__';
  static const _chartColors = _assetChartColors;
  static const _statuses = <String, String>{
    'AT_LOCATION': 'En ubicación',
    'STORED': 'Guardado',
    'IN_CUSTODY': 'Encargado',
    'IN_TRANSIT': 'En tránsito',
  };

  String _categoryFilter = _allFilter;
  int? _locationFilter;
  String _statusFilter = _allFilter;
  AssetValueBasis _basis = AssetValueBasis.estimated;
  int? _selectedCategoryIndex;

  @override
  void initState() {
    super.initState();
    if (widget.initialCategory != null &&
        AssetChartData.availableCategories(
          widget.assets,
        ).contains(widget.initialCategory)) {
      _categoryFilter = widget.initialCategory!;
    }
    if (widget.initialLocationId != null &&
        widget.locations.any(
          (location) => location['id'] == widget.initialLocationId,
        )) {
      _locationFilter = widget.initialLocationId;
    }
  }

  String _formatMoney(num value) =>
      'S/ ${NumberFormat("#,##0.00", "es_PE").format(value)}';

  String _formatCompact(num value) {
    final amount = value.abs() >= 1000000
        ? '${(value / 1000000).toStringAsFixed(1)} M'
        : value.abs() >= 1000
        ? '${(value / 1000).toStringAsFixed(1)} k'
        : value.toStringAsFixed(0);
    return 'S/ $amount';
  }

  List<Map<String, dynamic>> get _filteredAssets => AssetChartData.filterAssets(
    assets: widget.assets,
    category: _categoryFilter == _allFilter ? null : _categoryFilter,
    locationId: _locationFilter,
    status: _statusFilter == _allFilter ? null : _statusFilter,
  );

  List<Map<String, dynamic>> get _assetsWithoutStatusFilter =>
      AssetChartData.filterAssets(
        assets: widget.assets,
        category: _categoryFilter == _allFilter ? null : _categoryFilter,
        locationId: _locationFilter,
      );

  String _locationName(int? locationId) {
    for (final location in widget.locations) {
      if (location['id'] == locationId) {
        return location['name'] as String? ?? 'Ubicación';
      }
    }
    return 'Sin ubicación';
  }

  @override
  Widget build(BuildContext context) {
    final filteredAssets = _filteredAssets;
    final statusAssets = _assetsWithoutStatusFilter;
    final categoryGroups = AssetChartData.totalsByPrimaryCategory(
      filteredAssets,
      _basis,
    ).where((group) => group.value > 0).toList();
    final estimatedTotal = AssetChartData.total(
      filteredAssets,
      AssetValueBasis.estimated,
    );
    final purchaseTotal = AssetChartData.total(
      filteredAssets,
      AssetValueBasis.purchase,
    );
    final categories = AssetChartData.availableCategories(widget.assets);
    final colorScheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        const Text(
          'Análisis del patrimonio',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'Explora el valor y la distribución de tus bienes.',
          style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 14),
        _buildFilters(context, categories),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 24,
              runSpacing: 12,
              children: [
                _summaryValue(
                  context,
                  'Valor estimado actual',
                  _formatMoney(estimatedTotal),
                ),
                _summaryValue(
                  context,
                  'Costo de compra',
                  _formatMoney(purchaseTotal),
                ),
                _summaryValue(
                  context,
                  'Bienes',
                  filteredAssets.length.toString(),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<AssetValueBasis>(
            segments: const [
              ButtonSegment(
                value: AssetValueBasis.estimated,
                label: Text('Valor actual'),
              ),
              ButtonSegment(
                value: AssetValueBasis.purchase,
                label: Text('Precio de compra'),
              ),
            ],
            selected: {_basis},
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              setState(() {
                _basis = selection.first;
                _selectedCategoryIndex = null;
              });
            },
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= 700;
            final cardWidth = twoColumns
                ? (constraints.maxWidth - 12) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _buildCategoryChart(
                    context,
                    categoryGroups,
                    AssetChartData.total(filteredAssets, _basis),
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _buildLocationChart(context, filteredAssets),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        _buildStatusSummary(context, statusAssets),
        const SizedBox(height: 12),
        _buildTopAssets(context, filteredAssets),
      ],
    );
  }

  Widget _buildFilters(BuildContext context, List<String> categories) {
    final locations = widget.locations
        .map((location) => Map<String, dynamic>.from(location))
        .toList();

    Widget categoryDropdown() => DropdownButtonFormField<String>(
      initialValue: _categoryFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Categoría',
        prefixIcon: Icon(Icons.category_outlined),
        border: OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem(
          value: _allFilter,
          child: Text('Todas las categorías'),
        ),
        ...categories.map(
          (category) => DropdownMenuItem(
            value: category,
            child: Text(category, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: (value) =>
          setState(() => _categoryFilter = value ?? _allFilter),
    );

    Widget locationDropdown() => DropdownButtonFormField<int?>(
      initialValue: _locationFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Ubicación',
        prefixIcon: Icon(Icons.location_on_outlined),
        border: OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem<int?>(
          value: null,
          child: Text('Todas las ubicaciones'),
        ),
        ...locations.map(
          (location) => DropdownMenuItem<int?>(
            value: location['id'] as int,
            child: Text(
              location['name'] as String,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: (value) => setState(() => _locationFilter = value),
    );

    Widget statusDropdown() => DropdownButtonFormField<String>(
      initialValue: _statusFilter,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Situación',
        prefixIcon: Icon(Icons.inventory_2_outlined),
        border: OutlineInputBorder(),
      ),
      items: [
        const DropdownMenuItem(
          value: _allFilter,
          child: Text('Todas las situaciones'),
        ),
        ..._statuses.entries.map(
          (status) =>
              DropdownMenuItem(value: status.key, child: Text(status.value)),
        ),
      ],
      onChanged: (value) => setState(() => _statusFilter = value ?? _allFilter),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 700) {
              final width = (constraints.maxWidth - 24) / 3;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(width: width, child: categoryDropdown()),
                  SizedBox(width: width, child: locationDropdown()),
                  SizedBox(width: width, child: statusDropdown()),
                ],
              );
            }
            return Column(
              children: [
                categoryDropdown(),
                const SizedBox(height: 10),
                locationDropdown(),
                const SizedBox(height: 10),
                statusDropdown(),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _summaryValue(BuildContext context, String label, String value) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 130),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryChart(
    BuildContext context,
    List<AssetValueGroup> groups,
    double total,
  ) {
    final displayGroups = _limitGroups(groups, 6);
    final selectedIndex =
        _selectedCategoryIndex != null &&
            _selectedCategoryIndex! < displayGroups.length
        ? _selectedCategoryIndex
        : null;
    final selected = selectedIndex == null
        ? null
        : displayGroups[selectedIndex];
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Valor por categoría principal',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              'Cada bien se cuenta una sola vez, según su categoría principal.',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (displayGroups.isEmpty)
              const _AssetChartEmptyState(
                icon: Icons.pie_chart_outline,
                message: 'No hay valores para mostrar con estos filtros.',
              )
            else ...[
              SizedBox(
                height: 225,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        sectionsSpace: 3,
                        centerSpaceRadius: 52,
                        sections: [
                          for (
                            var index = 0;
                            index < displayGroups.length;
                            index++
                          )
                            PieChartSectionData(
                              value: displayGroups[index].value,
                              color: _chartColors[index % _chartColors.length],
                              radius: index == selectedIndex ? 60 : 50,
                              showTitle: false,
                              cornerRadius: 4,
                            ),
                        ],
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            final index =
                                response?.touchedSection?.touchedSectionIndex;
                            if (event.isInterestedForInteractions &&
                                index != null &&
                                index >= 0 &&
                                index < displayGroups.length) {
                              setState(() => _selectedCategoryIndex = index);
                            }
                          },
                        ),
                      ),
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                    ),
                    IgnorePointer(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            selected?.label ?? 'Total',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _formatMoney(selected?.value ?? total),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              for (var index = 0; index < displayGroups.length; index++)
                _buildLegendRow(
                  context,
                  displayGroups[index],
                  _chartColors[index % _chartColors.length],
                  total,
                  onTap: () => setState(() => _selectedCategoryIndex = index),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLocationChart(
    BuildContext context,
    List<Map<String, dynamic>> assets,
  ) {
    final current = AssetChartData.totalsByLocation(
      assets: assets,
      locations: widget.locations,
      basis: AssetValueBasis.estimated,
    );
    final purchase = AssetChartData.totalsByLocation(
      assets: assets,
      locations: widget.locations,
      basis: AssetValueBasis.purchase,
    );
    final currentByName = {for (final item in current) item.label: item.value};
    final purchaseByName = {
      for (final item in purchase) item.label: item.value,
    };
    final labels = current.take(6).map((item) => item.label).toList();
    final others = current.skip(6).map((item) => item.label).toList();
    if (others.isNotEmpty) labels.add('Otras ubicaciones');
    final currentValues = [
      for (final label in labels)
        label == 'Otras ubicaciones'
            ? others.fold<double>(
                0,
                (sum, name) => sum + (currentByName[name] ?? 0),
              )
            : currentByName[label] ?? 0,
    ];
    final purchaseValues = [
      for (final label in labels)
        label == 'Otras ubicaciones'
            ? others.fold<double>(
                0,
                (sum, name) => sum + (purchaseByName[name] ?? 0),
              )
            : purchaseByName[label] ?? 0,
    ];
    final maxValue = [
      ...currentValues,
      ...purchaseValues,
    ].fold<double>(0, math.max);
    final chartMax = maxValue <= 0 ? 1.0 : maxValue * 1.18;
    final interval = chartMax / 4;
    final textColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Valor por ubicación',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              'Comparación entre valor actual y precio de compra.',
              style: TextStyle(fontSize: 11, color: textColor),
            ),
            if (labels.isEmpty)
              const _AssetChartEmptyState(
                icon: Icons.location_on_outlined,
                message: 'No hay bienes para estas ubicaciones.',
              )
            else ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 235,
                child: BarChart(
                  BarChartData(
                    maxY: chartMax,
                    minY: 0,
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: interval,
                    ),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 48,
                          interval: interval,
                          getTitlesWidget: (value, _) => Text(
                            _formatCompact(value),
                            style: TextStyle(fontSize: 9, color: textColor),
                          ),
                        ),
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
                          reservedSize: 42,
                          getTitlesWidget: (value, _) {
                            final index = value.toInt();
                            if (index < 0 || index >= labels.length) {
                              return const SizedBox.shrink();
                            }
                            final label = labels[index];
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: SizedBox(
                                width: 70,
                                child: Text(
                                  label.length > 12
                                      ? '${label.substring(0, 11)}…'
                                      : label,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: textColor,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barGroups: [
                      for (var index = 0; index < labels.length; index++)
                        BarChartGroupData(
                          x: index,
                          barsSpace: 4,
                          barRods: [
                            BarChartRodData(
                              toY: currentValues[index],
                              color: _chartColors[0],
                              width: math.min(15, 70 / labels.length),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            BarChartRodData(
                              toY: purchaseValues[index],
                              color: _chartColors[1],
                              width: math.min(15, 70 / labels.length),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ],
                        ),
                    ],
                    barTouchData: BarTouchData(
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipItem: (group, rodIndex, rod, _) => BarTooltipItem(
                          '${labels[group.x]}\n'
                          '${rodIndex == 0 ? 'Valor actual' : 'Precio de compra'}\n'
                          '${_formatMoney(rod.toY)}',
                          const TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  _buildLegendLabel('Valor actual', _chartColors[0]),
                  _buildLegendLabel('Precio de compra', _chartColors[1]),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLegendRow(
    BuildContext context,
    AssetValueGroup group,
    Color color,
    double total, {
    VoidCallback? onTap,
  }) {
    final percentage = total <= 0 ? 0 : group.value / total * 100;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                group.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${percentage.toStringAsFixed(1)}%',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 10,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _formatMoney(group.value),
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendLabel(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontSize: 10)),
    ],
  );

  Widget _buildStatusSummary(
    BuildContext context,
    List<Map<String, dynamic>> assets,
  ) {
    final counts = <String, int>{
      for (final status in _statuses.keys) status: 0,
    };
    for (final asset in assets) {
      final status = asset['locationStatus'] as String? ?? 'AT_LOCATION';
      counts.update(status, (count) => count + 1, ifAbsent: () => 1);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Situación de los bienes',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final status in _statuses.entries)
                  Chip(
                    avatar: CircleAvatar(
                      backgroundColor:
                          _chartColors[_statuses.keys.toList().indexOf(
                                    status.key,
                                  ) %
                                  _chartColors.length]
                              .withValues(alpha: 0.18),
                      child: Text('${counts[status.key] ?? 0}'),
                    ),
                    label: Text(status.value),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopAssets(
    BuildContext context,
    List<Map<String, dynamic>> assets,
  ) {
    final sorted = [...assets]
      ..sort(
        (first, second) => AssetChartData.valueOf(
          second,
          _basis,
        ).compareTo(AssetChartData.valueOf(first, _basis)),
      );
    final topAssets = sorted.take(5).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Bienes de mayor valor',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            if (topAssets.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('No hay bienes para mostrar con estos filtros.'),
              )
            else
              ...topAssets.asMap().entries.map((entry) {
                final asset = entry.value;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor:
                        _chartColors[entry.key % _chartColors.length]
                            .withValues(alpha: 0.18),
                    child: Text('${entry.key + 1}'),
                  ),
                  title: Text(
                    asset['name'] as String? ?? 'Bien sin nombre',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_locationName(asset['locationId'] as int?)),
                  trailing: Text(
                    _formatMoney(AssetChartData.valueOf(asset, _basis)),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  List<AssetValueGroup> _limitGroups(List<AssetValueGroup> groups, int limit) {
    if (groups.length <= limit) return groups;
    final visible = groups.take(limit).toList();
    final otherTotal = groups
        .skip(limit)
        .fold<double>(0, (sum, group) => sum + group.value);
    return [...visible, (label: 'Otros', value: otherTotal)];
  }
}

class _AssetChartEmptyState extends StatelessWidget {
  final IconData icon;
  final String message;

  const _AssetChartEmptyState({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 190,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 32,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

const _assetChartColors = [
  AppColors.pastelSage,
  AppColors.pastelLavender,
  AppColors.pastelHoney,
  AppColors.pastelSky,
  AppColors.pastelCoral,
  Color(0xFF82A0BC),
  Color(0xFFBD8A70),
];

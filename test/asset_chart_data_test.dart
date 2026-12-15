import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/asset_chart_data.dart';

void main() {
  final assets = [
    {
      'id': 1,
      'category': 'Consolas',
      'categoriesJson': '["Consolas","Electrónico","Entretenimiento"]',
      'locationId': 1,
      'locationStatus': 'AT_LOCATION',
      'currentEstimatedValue': 800,
      'purchasePrice': 1000,
    },
    {
      'id': 2,
      'category': 'Electrónico',
      'categoriesJson': '["Electrónico","Entretenimiento"]',
      'locationId': 2,
      'locationStatus': 'IN_CUSTODY',
      'currentEstimatedValue': 300,
      'purchasePrice': 500,
    },
  ];

  test('counts each asset once under its primary category', () {
    final totals = AssetChartData.totalsByPrimaryCategory(
      assets,
      AssetValueBasis.estimated,
    );

    expect(totals, [
      (label: 'Consolas', value: 800.0),
      (label: 'Electrónico', value: 300.0),
    ]);
    expect(totals.fold<double>(0, (sum, group) => sum + group.value), 1100);
  });

  test('filters matching any tag together with location and status', () {
    final filtered = AssetChartData.filterAssets(
      assets: assets,
      category: 'Entretenimiento',
      locationId: 2,
      status: 'IN_CUSTODY',
    );

    expect(filtered.map((asset) => asset['id']), [2]);
  });
}

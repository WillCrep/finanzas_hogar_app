import 'dart:convert';

typedef AssetValueGroup = ({String label, double value});

enum AssetValueBasis { estimated, purchase }

class AssetChartData {
  static double valueOf(Map<String, dynamic> asset, AssetValueBasis basis) {
    final value = switch (basis) {
      AssetValueBasis.estimated => asset['currentEstimatedValue'],
      AssetValueBasis.purchase => asset['purchasePrice'],
    };
    return (value as num?)?.toDouble() ?? 0;
  }

  static double total(
    Iterable<Map<String, dynamic>> assets,
    AssetValueBasis basis,
  ) => assets.fold(0, (sum, asset) => sum + valueOf(asset, basis));

  static String primaryCategory(Map<String, dynamic> asset) {
    final category = (asset['category'] as String?)?.trim();
    if (category?.isNotEmpty == true) return category!;
    final categories = categoriesOf(asset);
    return categories.isEmpty ? 'Otros bienes' : categories.first;
  }

  static List<String> categoriesOf(Map<String, dynamic> asset) {
    final result = <String>{};
    final rawCategories = asset['categoriesJson'] as String?;
    if (rawCategories?.isNotEmpty == true) {
      final decoded = jsonDecode(rawCategories!);
      if (decoded is List) {
        result.addAll(
          decoded
              .whereType<String>()
              .map((category) => category.trim())
              .where((category) => category.isNotEmpty),
        );
      }
    }
    final primary = (asset['category'] as String?)?.trim();
    if (primary?.isNotEmpty == true) result.add(primary!);
    final custom = (asset['customCategory'] as String?)?.trim();
    if (custom?.isNotEmpty == true) result.add(custom!);
    return result.toList();
  }

  static List<String> availableCategories(
    Iterable<Map<String, dynamic>> assets,
  ) {
    final categories = <String>{};
    for (final asset in assets) {
      categories.addAll(categoriesOf(asset));
    }
    return categories.toList()..sort(
      (first, second) => first.toLowerCase().compareTo(second.toLowerCase()),
    );
  }

  static List<Map<String, dynamic>> filterAssets({
    required Iterable<Map<String, dynamic>> assets,
    String? category,
    int? locationId,
    String? status,
  }) {
    return assets.where((asset) {
      final categoryMatches =
          category == null || categoriesOf(asset).contains(category);
      final locationMatches =
          locationId == null || asset['locationId'] == locationId;
      final assetStatus = asset['locationStatus'] as String? ?? 'AT_LOCATION';
      final statusMatches = status == null || assetStatus == status;
      return categoryMatches && locationMatches && statusMatches;
    }).toList();
  }

  static List<AssetValueGroup> totalsByPrimaryCategory(
    Iterable<Map<String, dynamic>> assets,
    AssetValueBasis basis,
  ) {
    final totals = <String, double>{};
    for (final asset in assets) {
      final category = primaryCategory(asset);
      totals.update(
        category,
        (value) => value + valueOf(asset, basis),
        ifAbsent: () => valueOf(asset, basis),
      );
    }
    return _sortedGroups(totals);
  }

  static List<AssetValueGroup> totalsByLocation({
    required Iterable<Map<String, dynamic>> assets,
    required List<Map<String, dynamic>> locations,
    required AssetValueBasis basis,
  }) {
    final namesById = {
      for (final location in locations)
        location['id']: location['name'] as String,
    };
    final totals = <String, double>{};
    for (final asset in assets) {
      final label = namesById[asset['locationId']] ?? 'Sin ubicación';
      totals.update(
        label,
        (value) => value + valueOf(asset, basis),
        ifAbsent: () => valueOf(asset, basis),
      );
    }
    return _sortedGroups(totals);
  }

  static List<AssetValueGroup> _sortedGroups(Map<String, double> totals) =>
      totals.entries
          .map((entry) => (label: entry.key, value: entry.value))
          .toList()
        ..sort((first, second) => second.value.compareTo(first.value));
}

class NotionAssetImportRow {
  final int rowNumber;
  final String name;
  final double purchasePrice;
  final List<String> categories;
  final String? origin;

  NotionAssetImportRow({
    required this.rowNumber,
    required this.name,
    required this.purchasePrice,
    required List<String> categories,
    required this.origin,
  }) : categories = List.unmodifiable(categories);
}

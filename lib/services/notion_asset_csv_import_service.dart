import '../models/notion_asset_import_row.dart';

class NotionAssetCsvImportService {
  static List<NotionAssetImportRow> parse(String contents) {
    final rows = _parseCsv(contents);
    if (rows.isEmpty) throw const FormatException('El CSV está vacío.');

    final headerIndexes = <String, int>{};
    for (var index = 0; index < rows.first.length; index++) {
      headerIndexes[_normalize(rows.first[index])] = index;
    }

    int headerIndex(String name) {
      final index = headerIndexes[_normalize(name)];
      if (index == null) {
        throw FormatException('Falta la columna "$name".');
      }
      return index;
    }

    final nameIndex = headerIndex('Nombre');
    final priceIndex = headerIndex('Precio');
    final categoryIndex = headerIndex('Categoría');
    final originIndex = headerIndex('Origen');
    final requiredIndex = [
      nameIndex,
      priceIndex,
      categoryIndex,
      originIndex,
    ].reduce((first, second) => first > second ? first : second);

    final importedRows = <NotionAssetImportRow>[];
    for (var index = 1; index < rows.length; index++) {
      final cells = rows[index];
      if (cells.every((cell) => cell.trim().isEmpty)) continue;
      final rowNumber = index + 1;
      if (cells.length <= requiredIndex) {
        throw FormatException('Fila $rowNumber: faltan columnas.');
      }

      final name = cells[nameIndex].trim();
      if (name.isEmpty) {
        throw FormatException('Fila $rowNumber: falta el nombre.');
      }

      final price = _parsePrice(cells[priceIndex], rowNumber);
      final categories = cells[categoryIndex]
          .split(',')
          .map((category) => category.trim())
          .where((category) => category.isNotEmpty)
          .toList();
      if (categories.isEmpty) {
        throw FormatException('Fila $rowNumber: falta la categoría.');
      }

      final origin = cells[originIndex].trim();
      importedRows.add(
        NotionAssetImportRow(
          rowNumber: rowNumber,
          name: name,
          purchasePrice: price,
          categories: categories,
          origin: origin.isEmpty ? null : origin,
        ),
      );
    }

    if (importedRows.isEmpty) {
      throw const FormatException('El CSV no contiene bienes para importar.');
    }
    return importedRows;
  }

  static List<List<String>> _parseCsv(String contents) {
    final input = contents.startsWith('\uFEFF')
        ? contents.substring(1)
        : contents;
    final rows = <List<String>>[];
    final row = <String>[];
    final field = StringBuffer();
    var insideQuotes = false;

    void finishField() {
      row.add(field.toString());
      field.clear();
    }

    void finishRow() {
      finishField();
      rows.add(List<String>.from(row));
      row.clear();
    }

    for (var index = 0; index < input.length; index++) {
      final character = input[index];
      if (insideQuotes) {
        if (character == '"') {
          if (index + 1 < input.length && input[index + 1] == '"') {
            field.write('"');
            index++;
          } else {
            insideQuotes = false;
          }
        } else {
          field.write(character);
        }
        continue;
      }

      if (character == '"') {
        if (field.length != 0) {
          throw const FormatException('El CSV contiene comillas inválidas.');
        }
        insideQuotes = true;
      } else if (character == ',') {
        finishField();
      } else if (character == '\n' || character == '\r') {
        finishRow();
        if (character == '\r' &&
            index + 1 < input.length &&
            input[index + 1] == '\n') {
          index++;
        }
      } else {
        field.write(character);
      }
    }

    if (insideQuotes) {
      throw const FormatException('El CSV contiene una comilla sin cerrar.');
    }
    if (row.isNotEmpty || field.length != 0) finishRow();
    return rows
        .where((record) => record.any((cell) => cell.trim().isNotEmpty))
        .toList();
  }

  static String _normalize(String value) => value
      .replaceFirst('\uFEFF', '')
      .trim()
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u');

  static double _parsePrice(String value, int rowNumber) {
    var normalized = value.trim().replaceAll(' ', '').replaceAll('S/', '');
    if (normalized.contains(',') && normalized.contains('.')) {
      if (normalized.lastIndexOf(',') > normalized.lastIndexOf('.')) {
        normalized = normalized.replaceAll('.', '').replaceAll(',', '.');
      } else {
        normalized = normalized.replaceAll(',', '');
      }
    } else {
      normalized = normalized.replaceAll(',', '.');
    }
    final price = double.tryParse(normalized);
    if (price == null || !price.isFinite || price < 0) {
      throw FormatException('Fila $rowNumber: el precio no es válido.');
    }
    return price;
  }
}

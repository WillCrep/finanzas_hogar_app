import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/notion_asset_csv_import_service.dart';

void main() {
  group('NotionAssetCsvImportService.parse', () {
    test('ignores the Notion creation date and parses multiple categories', () {
      const csv =
          '\uFEFFNombre,Precio,Categoria,Origen,Fecha de creación\r\n'
          '"Set de cocina","16,99","Cocina, Organización",Tienda,'
          '"7 de agosto de 2026 8:05"\r\n';

      final rows = NotionAssetCsvImportService.parse(csv);

      expect(rows, hasLength(1));
      expect(rows.single.name, 'Set de cocina');
      expect(rows.single.purchasePrice, 16.99);
      expect(rows.single.categories, ['Cocina', 'Organización']);
      expect(rows.single.origin, 'Tienda');
    });

    test(
      'parses alternate header order and preserves commas in quoted names',
      () {
        const csv =
            'Nombre,Categoria,Origen,Precio\n'
            '"Mesa, plegable","Muebles, Comedor",Sodimac,"1.249,90"\n';

        final row = NotionAssetCsvImportService.parse(csv).single;

        expect(row.name, 'Mesa, plegable');
        expect(row.purchasePrice, 1249.90);
        expect(row.categories, ['Muebles', 'Comedor']);
      },
    );

    test('allows empty origin and rejects invalid prices', () {
      const validPrefix =
          'Nombre,Precio,Categoria,Origen\n'
          'Bien,10,Cocina,';
      expect(
        NotionAssetCsvImportService.parse('$validPrefix\n').single.origin,
        isNull,
      );
      expect(
        () => NotionAssetCsvImportService.parse(
          'Nombre,Precio,Categoria,Origen\n'
          'Bien,abc,Cocina,Tienda\n',
        ),
        throwsFormatException,
      );
    });
  });
}

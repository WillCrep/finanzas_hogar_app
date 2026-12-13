import 'dart:convert';

import 'api_service.dart';

class VoiceTransactionItem {
  final String productName;
  final double quantity;
  final double? unitPrice;
  final double? totalPrice;
  final String? categoryName;

  const VoiceTransactionItem({
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
    required this.categoryName,
  });
}

class VoiceTransactionResult {
  final String transactionType;
  final double? amount;
  final String? currency;
  final String? accountName;
  final String? categoryName;
  final String? description;
  final String? storeName;
  final String? transactionMethod;
  final String date;
  final bool isHousehold;
  final bool isHouseholdShared;
  final String confidence;
  final List<String> missing;
  final String originalText;
  final String? locationAddress;
  final List<VoiceTransactionItem> items;
  final String? reimbursementPerson;
  final double? reimbursementAmount;
  final String? reimbursementCurrency;
  final String? debtDirection;
  final String? debtPerson;
  final double? debtAmount;
  final String? debtTitle;
  final String? debtNote;

  const VoiceTransactionResult({
    required this.transactionType,
    required this.amount,
    required this.currency,
    required this.accountName,
    required this.categoryName,
    required this.description,
    required this.storeName,
    required this.transactionMethod,
    required this.date,
    required this.isHousehold,
    required this.isHouseholdShared,
    required this.confidence,
    required this.missing,
    required this.originalText,
    required this.locationAddress,
    required this.items,
    required this.reimbursementPerson,
    required this.reimbursementAmount,
    required this.reimbursementCurrency,
    required this.debtDirection,
    required this.debtPerson,
    required this.debtAmount,
    required this.debtTitle,
    required this.debtNote,
  });
}

class VoiceTransactionService {
  static Future<VoiceTransactionResult> interpret({
    required String spokenText,
    required List<dynamic> accounts,
    required List<dynamic> categories,
    required List<dynamic> transactionMethods,
  }) async {
    final text = spokenText.trim();
    if (text.isEmpty) {
      throw const FormatException('No se pudo reconocer texto en el audio.');
    }

    final availableAccounts = accounts
        .map(
          (account) => {
            'id': account['id'],
            'name': account['name'],
            'type': account['type'],
            'currency': account['currency'] ?? 'PEN',
          },
        )
        .toList();
    final availableCategories = categories
        .map(
          (category) => {
            'id': category['id'],
            'name': category['name'],
            'type': category['type'],
          },
        )
        .toList();
    final availableMethods = transactionMethods
        .map(
          (method) => {
            'name': method['name'],
            'appliesTo': method['appliesTo'],
          },
        )
        .toList();

    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final systemMessage =
        '''
Eres un parser de movimientos financieros en español. Interpreta el texto hablado y devuelve únicamente JSON válido.
Fecha local de referencia: $today.
Cuentas disponibles: ${jsonEncode(availableAccounts)}.
Categorías disponibles: ${jsonEncode(availableCategories)}.
Medios de pago disponibles: ${jsonEncode(availableMethods)}.

Reglas:
- transactionType debe ser EXPENSE o INCOME.
- amount es el importe positivo como número, sin símbolos.
- currency solo puede ser PEN, USD o EUR si se menciona o coincide inequívocamente con la cuenta.
- accountName y categoryName deben copiar exactamente un nombre de las listas disponibles.
- transactionMethod debe copiar exactamente un medio disponible cuando sea compatible.
- date debe usar formato YYYY-MM-DD; "hoy" es $today. Interpreta ayer, anteayer y fechas relativas.
- description es una descripción breve.
- storeName es el comercio o entidad si se menciona.
- locationAddress es una dirección o zona textual mencionada. No uses coordenadas ni inventes ubicaciones.
- items es una lista solo si el usuario detalló productos. Cada item tiene productName, quantity, unitPrice, totalPrice y categoryName. categoryName debe existir en las categorías disponibles o null.
- reimbursementPerson y reimbursementAmount indican a quién le debes cobrar/reembolso en un gasto. Usa solo si el usuario indicó explícitamente.
- debtDirection puede ser FROM_THIRD_PARTY (me deben), TO_THIRD_PARTY (yo debo) o TO_SELF (debo reponer una cuenta). Solo úsalo para una deuda independiente, no para un reembolso incluido dentro de un gasto.
- debtPerson, debtAmount, debtTitle y debtNote describen una deuda independiente si fue solicitada explícitamente.
- isHousehold solo debe ser true si explícitamente se indica que corresponde al hogar.
- isHouseholdShared solo debe ser true si explícitamente se indica que se compartirá o dividirá.
- Si falta una información necesaria, usa null y agrega su nombre en missing.
- No inventes cuentas, categorías, medios ni montos.
- confidence: high, medium o low.

Forma exacta:
{"transactionType":"EXPENSE","amount":null,"currency":null,"accountName":null,"categoryName":null,"description":"","storeName":null,"locationAddress":null,"items":[],"transactionMethod":null,"date":"$today","isHousehold":false,"isHouseholdShared":false,"reimbursementPerson":null,"reimbursementAmount":null,"reimbursementCurrency":null,"debtDirection":null,"debtPerson":null,"debtAmount":null,"debtTitle":null,"debtNote":null,"confidence":"low","missing":["amount"]}

Texto hablado:
$text
''';

    final response = await ApiService.groqChatCompletion([
      {'role': 'system', 'content': systemMessage},
      {'role': 'user', 'content': text},
    ]);
    final content =
        response['choices'] is List &&
            (response['choices'] as List).isNotEmpty &&
            (response['choices'] as List).first is Map
        ? ((response['choices'] as List).first as Map)['message'] is Map
              ? (((response['choices'] as List).first as Map)['message']
                        as Map)['content']
                    as String?
              : null
        : null;
    if (content == null || content.trim().isEmpty) {
      throw const FormatException(
        'La IA no pudo interpretar el movimiento por voz.',
      );
    }

    final trimmed = content
        .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start < 0 || end <= start) {
      throw const FormatException(
        'La IA devolvió un formato de movimiento no reconocido.',
      );
    }

    final decoded = jsonDecode(trimmed.substring(start, end + 1));
    if (decoded is! Map) {
      throw const FormatException(
        'La IA devolvió un formato de movimiento no reconocido.',
      );
    }

    final transactionType = decoded['transactionType'] == 'INCOME'
        ? 'INCOME'
        : 'EXPENSE';
    final rawAmount = decoded['amount'];
    final amount = rawAmount is num && rawAmount > 0
        ? rawAmount.toDouble()
        : null;
    final rawCurrency = decoded['currency'];
    final currency =
        rawCurrency is String &&
            const {'PEN', 'USD', 'EUR'}.contains(rawCurrency)
        ? rawCurrency
        : null;
    final rawDate = decoded['date'];
    final date = rawDate is String && DateTime.tryParse(rawDate) != null
        ? rawDate
        : today;
    final rawMissing = decoded['missing'];
    final missing = rawMissing is List
        ? rawMissing.whereType<String>().toList()
        : amount == null
        ? const <String>['amount']
        : const <String>[];
    final rawItems = decoded['items'];
    final items = <VoiceTransactionItem>[];
    if (rawItems is List) {
      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final name = rawItem['productName'];
        if (name is! String || name.trim().isEmpty) continue;
        final quantityValue = rawItem['quantity'];
        final unitValue = rawItem['unitPrice'];
        final totalValue = rawItem['totalPrice'];
        final categoryName = rawItem['categoryName'];
        items.add(
          VoiceTransactionItem(
            productName: name.trim(),
            quantity: quantityValue is num && quantityValue > 0
                ? quantityValue.toDouble()
                : 1,
            unitPrice: unitValue is num ? unitValue.toDouble() : null,
            totalPrice: totalValue is num ? totalValue.toDouble() : null,
            categoryName: categoryName is String ? categoryName.trim() : null,
          ),
        );
      }
    }
    final reimbursementPerson = decoded['reimbursementPerson'];
    final rawReimbursementAmount = decoded['reimbursementAmount'];
    final reimbursementCurrency = decoded['reimbursementCurrency'];
    final rawDebtAmount = decoded['debtAmount'];
    final debtDirection = decoded['debtDirection'];
    final debtPerson = decoded['debtPerson'];
    final debtTitle = decoded['debtTitle'];
    final debtNote = decoded['debtNote'];

    return VoiceTransactionResult(
      transactionType: transactionType,
      amount: amount,
      currency: currency,
      accountName: decoded['accountName'] is String
          ? decoded['accountName'] as String
          : null,
      categoryName: decoded['categoryName'] is String
          ? decoded['categoryName'] as String
          : null,
      description: decoded['description'] is String
          ? decoded['description'] as String
          : null,
      storeName: decoded['storeName'] is String
          ? decoded['storeName'] as String
          : null,
      transactionMethod: decoded['transactionMethod'] is String
          ? decoded['transactionMethod'] as String
          : null,
      date: date,
      isHousehold: decoded['isHousehold'] == true,
      isHouseholdShared: decoded['isHouseholdShared'] == true,
      confidence: decoded['confidence'] is String
          ? decoded['confidence'] as String
          : 'low',
      missing: missing,
      originalText: text,
      locationAddress: decoded['locationAddress'] is String
          ? decoded['locationAddress'] as String
          : null,
      items: List.unmodifiable(items),
      reimbursementPerson: reimbursementPerson is String
          ? reimbursementPerson
          : null,
      reimbursementAmount:
          rawReimbursementAmount is num && rawReimbursementAmount > 0
          ? rawReimbursementAmount.toDouble()
          : null,
      reimbursementCurrency:
          reimbursementCurrency is String &&
              const {'PEN', 'USD', 'EUR'}.contains(reimbursementCurrency)
          ? reimbursementCurrency
          : currency,
      debtDirection:
          debtDirection is String &&
              const {
                'FROM_THIRD_PARTY',
                'TO_THIRD_PARTY',
                'TO_SELF',
              }.contains(debtDirection)
          ? debtDirection
          : null,
      debtPerson: debtPerson is String ? debtPerson : null,
      debtAmount: rawDebtAmount is num && rawDebtAmount > 0
          ? rawDebtAmount.toDouble()
          : null,
      debtTitle: debtTitle is String ? debtTitle : null,
      debtNote: debtNote is String ? debtNote : null,
    );
  }
}

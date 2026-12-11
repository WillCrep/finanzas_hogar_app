import 'dart:convert';

import 'package:http/http.dart' as http;

class ExchangeRateQuote {
  const ExchangeRateQuote({
    required this.date,
    required this.usdToPen,
    required this.provider,
  });

  final DateTime date;
  final double usdToPen;
  final String provider;
}

class ExchangeRateService {
  static const _maxFallbackDays = 7;
  static const _requestTimeout = Duration(seconds: 12);

  static bool accountSupportsCurrency({
    required String accountCurrency,
    required String transactionCurrency,
    required bool multiCurrency,
  }) {
    final account = accountCurrency.toUpperCase();
    final transaction = transactionCurrency.toUpperCase();
    if (account == transaction) return true;
    return multiCurrency && supportsConversion(from: account, to: transaction);
  }

  static bool supportsConversion({
    required String from,
    required String to,
  }) {
    final source = from.toUpperCase();
    final target = to.toUpperCase();
    return source == target ||
        {source, target}.containsAll({'PEN', 'USD'});
  }

  static Future<double> getUsdToPenRate({DateTime? date}) async {
    final quote = await getUsdToPenQuote(date: date);
    return quote.usdToPen;
  }

  static Future<ExchangeRateQuote> getUsdToPenQuote({
    DateTime? date,
    http.Client? client,
    DateTime? now,
  }) async {
    final currentDate = _dateOnly(now ?? DateTime.now());
    final requestedDate = _dateOnly(date ?? currentDate);
    final errors = <String>[];

    Future<ExchangeRateQuote?> tryProvider(
      Future<ExchangeRateQuote?> Function() query,
    ) async {
      try {
        return await query();
      } on Exception catch (error) {
        errors.add(error.toString());
        return null;
      }
    }

    final bcrpQuote = await tryProvider(
      () => _getBcrpQuote(requestedDate, client),
    );
    if (bcrpQuote != null) return bcrpQuote;

    if (_isSameDay(requestedDate, currentDate)) {
      final currentQuote = await tryProvider(
        () => _getLatestExchangeRateApiQuote(currentDate, client),
      );
      if (currentQuote != null) return currentQuote;
    }

    final sunatQuote = await tryProvider(
      () => _getSunatQuote(requestedDate, client),
    );
    if (sunatQuote != null) return sunatQuote;

    for (var daysBack = 1; daysBack <= _maxFallbackDays; daysBack++) {
      final candidate = requestedDate.subtract(Duration(days: daysBack));
      final previousBcrpQuote = await tryProvider(
        () => _getBcrpQuote(candidate, client),
      );
      if (previousBcrpQuote != null) return previousBcrpQuote;

      final previousSunatQuote = await tryProvider(
        () => _getSunatQuote(candidate, client),
      );
      if (previousSunatQuote != null) return previousSunatQuote;
    }

    final detail = errors.isEmpty ? '' : ' Detalle: ${errors.last}';
    throw FormatException(
      'No se encontró una cotización publicada para ${_formatDate(requestedDate)} '
      'ni en los siete días anteriores.$detail',
    );
  }

  static Future<ExchangeRateQuote?> _getBcrpQuote(
    DateTime date,
    http.Client? client,
  ) async {
    final dateValue = _formatDate(date);
    final uri = Uri.https(
      'estadisticas.bcrp.gob.pe',
      '/estadisticas/series/api/PD04638PD/json/$dateValue/$dateValue',
    );
    final response = await _get(uri, client);
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw FormatException('BCRP respondió HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> || decoded['periods'] is! List) {
      throw const FormatException('Respuesta de BCRP no reconocida.');
    }
    final periods = decoded['periods'] as List<dynamic>;
    if (periods.isEmpty || periods.first is! Map) return null;
    final values = (periods.first as Map)['values'];
    if (values is! List || values.isEmpty) return null;
    final rawRate = values.first.toString().trim();
    if (rawRate.toLowerCase() == 'n.d.') return null;
    final rate = num.tryParse(rawRate)?.toDouble();
    if (rate == null || !rate.isFinite || rate <= 0) {
      throw const FormatException('BCRP no devolvió un tipo de cambio válido.');
    }
    return ExchangeRateQuote(date: date, usdToPen: rate, provider: 'BCRP');
  }

  static Future<ExchangeRateQuote?> _getSunatQuote(
    DateTime date,
    http.Client? client,
  ) async {
    final uri = Uri.https('api.apis.net.pe', '/v1/tipo-cambio-sunat', {
      'fecha': _formatDate(date),
    });
    final response = await _get(uri, client);
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw FormatException('SUNAT respondió HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body);
    final record = switch (decoded) {
      List<dynamic> values when values.isNotEmpty => values.first,
      Map<String, dynamic> value => value,
      _ => null,
    };
    if (record == null) return null;
    if (record is! Map<String, dynamic>) {
      throw const FormatException('Respuesta de SUNAT no reconocida.');
    }
    final rate = num.tryParse('${record['venta']}')?.toDouble();
    if (rate == null || !rate.isFinite || rate <= 0) {
      throw const FormatException(
        'SUNAT no devolvió un tipo de cambio válido.',
      );
    }
    final responseDate = DateTime.tryParse('${record['fecha']}');
    return ExchangeRateQuote(
      date: responseDate == null ? date : _dateOnly(responseDate),
      usdToPen: rate,
      provider: 'SUNAT',
    );
  }

  static Future<ExchangeRateQuote> _getLatestExchangeRateApiQuote(
    DateTime fallbackDate,
    http.Client? client,
  ) async {
    final uri = Uri.https('open.er-api.com', '/v6/latest/USD');
    final response = await _get(uri, client);
    if (response.statusCode != 200) {
      throw FormatException(
        'ExchangeRate-API respondió HTTP ${response.statusCode}.',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> ||
        decoded['result'] != 'success' ||
        decoded['rates'] is! Map) {
      throw const FormatException(
        'Respuesta de ExchangeRate-API no reconocida.',
      );
    }
    final rates = decoded['rates'] as Map;
    final rate = num.tryParse('${rates['PEN']}')?.toDouble();
    if (rate == null || !rate.isFinite || rate <= 0) {
      throw const FormatException(
        'ExchangeRate-API no devolvió una tasa USD/PEN válida.',
      );
    }
    final updatedAtEpoch = num.tryParse(
      '${decoded['time_last_update_unix']}',
    )?.toInt();
    final updatedAt = updatedAtEpoch == null
        ? DateTime.tryParse('${decoded['time_last_update_utc']}')
        : DateTime.fromMillisecondsSinceEpoch(
            updatedAtEpoch * 1000,
            isUtc: true,
          );
    final quoteDate = updatedAt == null
        ? fallbackDate
        : _dateOnly(updatedAt.toUtc().subtract(const Duration(hours: 5)));
    return ExchangeRateQuote(
      date: quoteDate,
      usdToPen: rate,
      provider: 'ExchangeRate-API',
    );
  }

  static Future<http.Response> _get(Uri uri, http.Client? client) =>
      (client == null ? http.get(uri) : client.get(uri)).timeout(
        _requestTimeout,
      );

  static DateTime _dateOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  static bool _isSameDay(DateTime first, DateTime second) =>
      first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static double convert({
    required double amount,
    required String from,
    required String to,
    required double usdToPen,
  }) {
    if (!amount.isFinite || amount < 0) {
      throw ArgumentError.value(amount, 'amount', 'Debe ser un monto válido.');
    }
    if (!usdToPen.isFinite || usdToPen <= 0) {
      throw ArgumentError.value(
        usdToPen,
        'usdToPen',
        'Debe ser mayor que cero.',
      );
    }
    final source = from.toUpperCase();
    final target = to.toUpperCase();
    if (source == target) return amount;
    if (source == 'USD' && target == 'PEN') return amount * usdToPen;
    if (source == 'PEN' && target == 'USD') return amount / usdToPen;
    throw UnsupportedError('Conversión no disponible: $source a $target.');
  }
}

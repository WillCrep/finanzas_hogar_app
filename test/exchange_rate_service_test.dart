import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:finanzas_hogar_app/services/exchange_rate_service.dart';

void main() {
  test(
    'allows matching and PEN/USD currencies for multi-currency accounts',
    () {
      expect(
        ExchangeRateService.accountSupportsCurrency(
          accountCurrency: 'PEN',
          transactionCurrency: 'USD',
          multiCurrency: true,
        ),
        isTrue,
      );
      expect(
        ExchangeRateService.accountSupportsCurrency(
          accountCurrency: 'PEN',
          transactionCurrency: 'USD',
          multiCurrency: false,
        ),
        isFalse,
      );
      expect(
        ExchangeRateService.accountSupportsCurrency(
          accountCurrency: 'PEN',
          transactionCurrency: 'PEN',
          multiCurrency: false,
        ),
        isTrue,
      );
      expect(
        ExchangeRateService.accountSupportsCurrency(
          accountCurrency: 'PEN',
          transactionCurrency: 'EUR',
          multiCurrency: true,
        ),
        isFalse,
      );
    },
  );

  test('converts between PEN and USD using the supplied rate', () {
    expect(
      ExchangeRateService.convert(
        amount: 10,
        from: 'USD',
        to: 'PEN',
        usdToPen: 3.75,
      ),
      37.5,
    );
    expect(
      ExchangeRateService.convert(
        amount: 37.5,
        from: 'PEN',
        to: 'USD',
        usdToPen: 3.75,
      ),
      10,
    );
  });

  test('rejects unsupported currency pairs', () {
    expect(
      ExchangeRateService.supportsConversion(from: 'USD', to: 'PEN'),
      isTrue,
    );
    expect(
      ExchangeRateService.supportsConversion(from: 'EUR', to: 'PEN'),
      isFalse,
    );
    expect(
      () => ExchangeRateService.convert(
        amount: 10,
        from: 'EUR',
        to: 'PEN',
        usdToPen: 3.75,
      ),
      throwsUnsupportedError,
    );
  });

  test(
    'uses the latest published quote when the requested date is missing',
    () async {
      final queriedDates = <String>[];
      final client = MockClient((request) async {
        if (request.url.host == 'estadisticas.bcrp.gob.pe') {
          return http.Response(
            '{"periods":[{"name":"01.Dec.26","values":["n.d."]}]}',
            200,
          );
        }
        final date = request.url.queryParameters['fecha']!;
        queriedDates.add(date);
        if (date != '2026-11-30') {
          return http.Response('{"message":"Not found"}', 404);
        }
        return http.Response('{"fecha":"2026-11-30","venta":3.465}', 200);
      });
      addTearDown(client.close);

      final quote = await ExchangeRateService.getUsdToPenQuote(
        date: DateTime(2026, 12, 1),
        client: client,
        now: DateTime(2026, 12, 2),
      );

      expect(queriedDates, ['2026-12-01', '2026-11-30']);
      expect(quote.date, DateTime(2026, 11, 30));
      expect(quote.usdToPen, 3.465);
      expect(quote.provider, 'SUNAT');
    },
  );

  test('uses the exact BCRP quote before other providers', () async {
    final requestedUrls = <Uri>[];
    final client = MockClient((request) async {
      requestedUrls.add(request.url);
      return http.Response(
        '{"periods":[{"name":"01.Dec.26","values":["3.46"]}]}',
        200,
      );
    });
    addTearDown(client.close);

    final quote = await ExchangeRateService.getUsdToPenQuote(
      date: DateTime(2026, 12, 1),
      client: client,
      now: DateTime(2026, 12, 1),
    );

    expect(quote.date, DateTime(2026, 12, 1));
    expect(quote.usdToPen, 3.46);
    expect(quote.provider, 'BCRP');
    expect(requestedUrls, hasLength(1));
    expect(requestedUrls.single.host, 'estadisticas.bcrp.gob.pe');
    expect(requestedUrls.single.path, contains('/json/2026-12-01/2026-12-01'));
  });

  test('uses ExchangeRate-API only as a fallback for today', () async {
    final requestedHosts = <String>[];
    final client = MockClient((request) async {
      requestedHosts.add(request.url.host);
      if (request.url.host == 'estadisticas.bcrp.gob.pe') {
        return http.Response(
          '{"periods":[{"name":"01.Dec.26","values":["n.d."]}]}',
          200,
        );
      }
      if (request.url.host == 'open.er-api.com') {
        return http.Response(
          '{"result":"success","rates":{"PEN":3.47},'
          '"time_last_update_unix":1796083351,'
          '"time_last_update_utc":"Tue, 01 Dec 2026 00:02:31 +0000"}',
          200,
        );
      }
      fail('No se esperaba consultar ${request.url.host}');
    });
    addTearDown(client.close);

    final quote = await ExchangeRateService.getUsdToPenQuote(
      date: DateTime(2026, 12, 1),
      client: client,
      now: DateTime(2026, 12, 1),
    );

    expect(requestedHosts, ['estadisticas.bcrp.gob.pe', 'open.er-api.com']);
    expect(quote.provider, 'ExchangeRate-API');
    expect(quote.usdToPen, 3.47);
    expect(quote.date, DateTime(2026, 11, 30));
  });

  test('does not use the current rate API for a past date', () async {
    final requestedHosts = <String>[];
    final client = MockClient((request) async {
      requestedHosts.add(request.url.host);
      if (request.url.host == 'estadisticas.bcrp.gob.pe') {
        return http.Response(
          '{"periods":[{"name":"30.Nov.26","values":["n.d."]}]}',
          200,
        );
      }
      if (request.url.host == 'api.apis.net.pe') {
        return http.Response('{"fecha":"2026-11-30","venta":3.465}', 200);
      }
      fail('No se esperaba consultar ${request.url.host}');
    });
    addTearDown(client.close);

    final quote = await ExchangeRateService.getUsdToPenQuote(
      date: DateTime(2026, 11, 30),
      client: client,
      now: DateTime(2026, 12, 1),
    );

    expect(requestedHosts, ['estadisticas.bcrp.gob.pe', 'api.apis.net.pe']);
    expect(quote.provider, 'SUNAT');
    expect(quote.date, DateTime(2026, 11, 30));
  });
}

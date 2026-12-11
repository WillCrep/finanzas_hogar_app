import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiService {
  // Tu URL de producción en Azure
  static const String baseUrl =
      'https://jolly-mud-018639f0f.7.azurestaticapps.net/api'; //'http://192.168.18.22:7071/api';

  // Acumulador de Logs para diagnóstico
  static String allLogs = '=== INICIO DEL REGISTRO ===\n';
  static String get lastLog => allLogs; // 👈 Alias para compatibilidad

  static void log(String message) {
    final timestamp = DateTime.now().toIso8601String().substring(11, 19);
    final entry = '[$timestamp] $message\n';
    allLogs += entry;
    print(entry);
  }

  static Future<String?> saveLogToDownloads() async {
    try {
      final downloadDir = Directory('/storage/emulated/0/Download');
      if (!downloadDir.existsSync()) {
        downloadDir.createSync(recursive: true);
      }
      final file = File(
        '${downloadDir.path}/log_finanzas_${DateTime.now().millisecondsSinceEpoch}.txt',
      );
      await file.writeAsString(allLogs);
      return file.path;
    } catch (e) {
      log('Error guardando log: $e');
      return null;
    }
  }

  // GESTIÓN DE SESIÓN
  static Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', token.trim());
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }

  static Future<void> saveCachedProfile(Map<String, dynamic> profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('cached_profile', jsonEncode(profile));
  }

  static Future<Map<String, dynamic>?> getCachedProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final profile = prefs.getString('cached_profile');
    if (profile == null) return null;
    return jsonDecode(profile) as Map<String, dynamic>;
  }

  static Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jwt_token');
  }

  // Asociación exclusivamente local. No se envían datos financieros.
  static Future<void> saveLocalAccountLink(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('local_account_email', email.trim().toLowerCase());
  }

  static Future<String?> getLocalAccountLink() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('local_account_email');
  }

  // =========================================================================
  // CABECERA ESTÁNDAR ÚNICA PARA TODAS LAS PETICIONES
  // =========================================================================
  static Future<Map<String, String>> _getHeaders() async {
    final token = await getToken();
    return {'Content-Type': 'application/json', 'x-access-token': token ?? ''};
  }

  static Future<Map<String, dynamic>> groqChatCompletion(
    List<Map<String, String>> messages,
  ) async {
    final body = jsonEncode({
      'messages': messages,
      'temperature': 0.3,
      'max_tokens': 1200,
    });
    if (utf8.encode(body).length > 44_000) {
      throw const ApiServiceException(
        'La consulta y su contexto superan el límite permitido. '
        'Inicia una conversación nueva e inténtalo otra vez.',
      );
    }

    late final http.Response response;
    try {
      response = await http
          .post(
            Uri.parse('$baseUrl/groq/chat/completions'),
            headers: await _getHeaders(),
            body: body,
          )
          .timeout(const Duration(seconds: 50));
    } on TimeoutException {
      throw const ApiServiceException(
        'La consulta tardó demasiado. Comprueba tu conexión e inténtalo otra vez.',
      );
    } on SocketException {
      throw const ApiServiceException(
        'No se pudo conectar con el servicio de IA. Comprueba tu conexión.',
      );
    }
    if (response.statusCode != 200) {
      final message = switch (response.statusCode) {
        401 => 'La sesión expiró. Vuelve a iniciar sesión.',
        413 => 'La consulta supera el tamaño permitido por el servicio.',
        429 =>
          'Alcanzaste el límite temporal de consultas de IA. '
              'Espera un minuto e inténtalo de nuevo.',
        502 => 'El proveedor de IA no está disponible en este momento.',
        503 => 'El servicio de IA no está configurado o no está disponible.',
        _ =>
          _apiErrorMessage(response.body) ??
              'No se pudo completar la consulta de IA '
                  '(HTTP ${response.statusCode}).',
      };
      throw ApiServiceException(message, statusCode: response.statusCode);
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'El servicio de IA devolvió una respuesta no reconocida.',
      );
    }
    return decoded;
  }

  static String? _apiErrorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && decoded['error'] is String) {
        final message = (decoded['error'] as String).trim();
        return message.isEmpty
            ? null
            : message.substring(0, message.length.clamp(0, 240));
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  // 1. LOGIN
  static Future<bool> login(String email, String password) async {
    final url = '$baseUrl/bnk/auth/login';
    log('POST Login a: $url');
    try {
      final res = await http
          .post(
            Uri.parse(url),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'email': email, 'password': password}),
          )
          .timeout(const Duration(seconds: 40));

      log('Login HTTP ${res.statusCode} -> ${res.body}');
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        await saveToken(data['token']);
        return true;
      }
    } catch (e, stack) {
      log('Excepción Login: $e\n$stack');
    }
    return false;
  }

  // 2. REGISTRO
  static Future<bool> register({
    required String fullName,
    required String email,
    required String password,
    String? householdName,
    String? inviteCode,
  }) async {
    final url = '$baseUrl/bnk/auth/register';
    log('POST Register a: $url');
    try {
      final res = await http
          .post(
            Uri.parse(url),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'fullName': fullName,
              'email': email,
              'password': password,
              'householdName': householdName?.isEmpty == true
                  ? null
                  : householdName,
              'inviteCode': inviteCode?.isEmpty == true ? null : inviteCode,
            }),
          )
          .timeout(const Duration(seconds: 40));

      log('Register HTTP ${res.statusCode} -> ${res.body}');
      if (res.statusCode == 201) {
        final data = jsonDecode(res.body);
        await saveToken(data['token']);
        return true;
      }
    } catch (e, stack) {
      log('Excepción Register: $e\n$stack');
    }
    return false;
  }

  // 3. CARGA INICIAL
  static Future<Map<String, dynamic>?> getInitialData() async {
    final url = '$baseUrl/finance/init';
    log('GET Init a: $url');
    try {
      final res = await http
          .get(Uri.parse(url), headers: await _getHeaders())
          .timeout(const Duration(seconds: 40));
      log('Respuesta /init HTTP ${res.statusCode}: ${res.body}');
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (e, stack) {
      log('Excepción /init: $e\n$stack');
    }
    return null;
  }

  // 4. TRANSACCIONES PAGINADAS Y FILTROS
  static Future<Map<String, dynamic>?> getTransactionsPaginated({
    int page = 1,
    int pageSize = 20,
    String scope = 'ALL',
    String? type,
    int? accountId,
    int? categoryId,
    String? search,
  }) async {
    try {
      final queryParams = <String, String>{
        'page': page.toString(),
        'pageSize': pageSize.toString(),
        'scope': scope,
      };

      if (type != null && type.isNotEmpty) queryParams['type'] = type;
      if (accountId != null && accountId > 0)
        queryParams['accountId'] = accountId.toString();
      if (categoryId != null && categoryId > 0)
        queryParams['categoryId'] = categoryId.toString();
      if (search != null && search.trim().isNotEmpty)
        queryParams['search'] = search.trim();

      final uri = Uri.parse(
        '$baseUrl/finance/transactions',
      ).replace(queryParameters: queryParams);
      log('GET Transactions a: $uri');

      final res = await http
          .get(uri, headers: await _getHeaders())
          .timeout(const Duration(seconds: 40));
      log('Respuesta /transactions HTTP ${res.statusCode} -> ${res.body}');

      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (e, stack) {
      log('Excepción /transactions: $e\n$stack');
    }
    return null;
  }

  // 5. REGISTRAR TRANSACCIÓN CON ÍTEMS Y UBICACIÓN
  static Future<bool> createTransaction({
    required int accountId,
    required int? categoryId,
    required double amount,
    required String type,
    required String date,
    required String description,
    required bool isHouseholdExpense,
    String? storeName,
    String? locationAddress,
    List<Map<String, dynamic>>? items,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/transactions'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'accountId': accountId,
              'categoryId': categoryId,
              'amount': amount,
              'transactionType': type,
              'transactionDate': date,
              'description': description,
              'isHouseholdExpense': isHouseholdExpense,
              'storeName': storeName,
              'locationAddress': locationAddress,
              'items': items,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (e) {
      log('Excepción createTransaction: $e');
      return false;
    }
  }

  // 6. CUENTAS CRUD
  static Future<bool> createAccount({
    required String name,
    required int accountTypeId,
    required double initialBalance,
    required String currency,
    required bool isSharedHousehold,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/accounts'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'name': name,
              'accountTypeId': accountTypeId,
              'initialBalance': initialBalance,
              'currency': currency,
              'isSharedHousehold': isSharedHousehold,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> updateAccount({
    required int accountId,
    required String name,
    required int accountTypeId,
    required String currency,
    required bool isSharedHousehold,
  }) async {
    try {
      final res = await http
          .put(
            Uri.parse('$baseUrl/finance/accounts'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'accountId': accountId,
              'name': name,
              'accountTypeId': accountTypeId,
              'currency': currency,
              'isSharedHousehold': isSharedHousehold,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> deleteAccount(int accountId) async {
    try {
      final res = await http
          .delete(
            Uri.parse('$baseUrl/finance/accounts/$accountId'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // 7. PATRIMONIO / INVENTARIO
  static Future<List<dynamic>?> getAssets() async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl/finance/assets'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 40));
      if (res.statusCode == 200) return jsonDecode(res.body);
      log('Error /assets HTTP ${res.statusCode}: ${res.body}');
    } catch (e) {
      log('Excepción /assets: $e');
    }
    return null;
  }

  static Future<bool> createAsset({
    required String name,
    required String category,
    required double purchasePrice,
    required double currentEstimatedValue,
    String? roomLocation,
    String? warrantyDate,
    required bool isSharedHousehold,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/assets'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'name': name,
              'category': category,
              'purchasePrice': purchasePrice,
              'currentEstimatedValue': currentEstimatedValue,
              'roomLocation': roomLocation,
              'warrantyExpirationDate': warrantyDate,
              'isSharedHousehold': isSharedHousehold,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  // 8. SUSCRIPCIONES Y PAGOS FIJOS (CON MONEDA DINÁMICA)
  static Future<bool> createSubscription({
    required String name,
    required double amount,
    required int dueDay,
    required int accountId,
    required String currency,
    required bool isSharedHousehold,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/subscriptions'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'name': name,
              'amount': amount,
              'dueDay': dueDay,
              'accountId': accountId,
              'currency': currency,
              'isSharedHousehold': isSharedHousehold,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<List<dynamic>?> getSubscriptions() async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl/finance/subscriptions'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 40));
      if (res.statusCode == 200) return jsonDecode(res.body);
      log('Error /subscriptions HTTP ${res.statusCode}: ${res.body}');
    } catch (e) {
      log('Excepción /subscriptions: $e');
    }
    return null;
  }

  // 9. METAS DE AHORRO (CON MONEDA DINÁMICA)
  static Future<bool> createSavingsGoal({
    required String name,
    required double targetAmount,
    required double currentSavedAmount,
    required String currency,
    required bool isSharedHousehold,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/goals'),
            headers: await _getHeaders(),
            body: jsonEncode({
              'name': name,
              'targetAmount': targetAmount,
              'currentSavedAmount': currentSavedAmount,
              'currency': currency,
              'isSharedHousehold': isSharedHousehold,
            }),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<List<dynamic>?> getSavingsGoals() async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl/finance/goals'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 40));
      if (res.statusCode == 200) return jsonDecode(res.body);
      log('Error /goals HTTP ${res.statusCode}: ${res.body}');
    } catch (e) {
      log('Excepción /goals: $e');
    }
    return null;
  }

  // 10. BALANCE DEL HOGAR (SPLITWISE)
  static Future<Map<String, dynamic>?> getHouseholdSettlement() async {
    try {
      final res = await http
          .get(
            Uri.parse('$baseUrl/finance/household/settlement'),
            headers: await _getHeaders(),
          )
          .timeout(const Duration(seconds: 40));
      if (res.statusCode == 200) return jsonDecode(res.body);
    } catch (_) {}
    return null;
  }

  // 11. CATEGORÍAS
  static Future<bool> createCategory({
    required String name,
    required String type,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$baseUrl/finance/categories'),
            headers: await _getHeaders(),
            body: jsonEncode({'name': name, 'type': type, 'color': '#6BA292'}),
          )
          .timeout(const Duration(seconds: 40));
      return res.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  // 12. ESCANEAR BOLETA CON 1 O VARIAS FOTOS
  static Future<Map<String, dynamic>?> scanReceipt(
    List<String> imagesBase64,
  ) async {
    final url = '$baseUrl/finance/scan-receipt';
    log('POST ScanReceipt (${imagesBase64.length} foto/s) a: $url');
    try {
      final res = await http
          .post(
            Uri.parse(url),
            headers: await _getHeaders(),
            body: jsonEncode({'imagesBase64': imagesBase64}),
          )
          .timeout(const Duration(seconds: 50));

      log('Respuesta Scan HTTP ${res.statusCode} -> ${res.body}');
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (e, stack) {
      log('Excepción en ScanReceipt: $e\n$stack');
    }
    return null;
  }
}

class ApiServiceException implements Exception {
  final String message;
  final int? statusCode;

  const ApiServiceException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

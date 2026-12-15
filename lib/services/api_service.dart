import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiService {
  // Tu URL de producción en Azure
  static const String baseUrl =
      'https://jolly-mud-018639f0f.7.azurestaticapps.net/api'; //'http://192.168.18.22:7071/api';
  static const _accessTokenKey = 'jwt_token';
  static const _refreshTokenKey = 'refresh_token';
  static http.Client _httpClient = _AuthenticatedClient(http.Client());
  static void Function()? onSessionExpired;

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
  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accessTokenKey, accessToken.trim());
    await prefs.setString(_refreshTokenKey, refreshToken.trim());
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_accessTokenKey);
  }

  static Future<String> getAuthenticatedUserId() async {
    final token = await getToken();
    if (token == null) {
      throw const ApiServiceException('Inicia sesión para continuar.');
    }
    final parts = token.split('.');
    if (parts.length != 3) {
      throw const ApiServiceException('La sesión guardada no es válida.');
    }
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final subject = payload is Map<String, dynamic> ? payload['sub'] : null;
      final userId = subject?.toString();
      if (userId == null || !RegExp(r'^[1-9]\d*$').hasMatch(userId)) {
        throw const ApiServiceException(
          'La sesión no contiene un usuario válido.',
        );
      }
      return userId;
    } on FormatException {
      throw const ApiServiceException('La sesión guardada no es válida.');
    }
  }

  static Future<String?> getRefreshToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_refreshTokenKey);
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

  static Future<bool> _saveAuthTokens(String body) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_accessTokenKey);
    await preferences.remove(_refreshTokenKey);
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return false;
    final accessToken = _accessTokenFrom(decoded);
    final refreshToken = decoded['refreshToken'];
    if (accessToken is! String ||
        accessToken.trim().isEmpty ||
        refreshToken is! String ||
        refreshToken.trim().isEmpty) {
      return false;
    }
    await saveTokens(accessToken: accessToken, refreshToken: refreshToken);
    return true;
  }

  static Object? _accessTokenFrom(Map<String, dynamic> data) {
    final accessToken = data['accessToken'];
    if (accessToken is String && accessToken.trim().isNotEmpty) {
      return accessToken;
    }
    return data['token'];
  }

  static Future<void> logout() async {
    try {
      final refreshToken = await getRefreshToken();
      if (refreshToken != null && refreshToken.isNotEmpty) {
        try {
          final response = await _httpClient
              .post(
                Uri.parse('$baseUrl/bnk/auth/logout'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({'refreshToken': refreshToken}),
              )
              .timeout(const Duration(seconds: 40));
          if (response.statusCode < 200 || response.statusCode >= 300) {
            log('Logout HTTP ${response.statusCode}');
          }
        } catch (error) {
          log('Error al cerrar sesión en el servidor: $error');
        }
      }
    } finally {
      await _clearTokens();
    }
  }

  static Future<void> _clearTokens({bool notify = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_accessTokenKey);
    await prefs.remove(_refreshTokenKey);
    if (notify) onSessionExpired?.call();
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

  static Future<Map<String, String>> _getHeaders() async => {
    'Content-Type': 'application/json',
  };

  static Future<Map<String, dynamic>> requestJson({
    required String method,
    required String path,
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
  }) async {
    final normalizedPath = path.startsWith('/') ? path.substring(1) : path;
    final uri = Uri.parse(
      '$baseUrl/$normalizedPath',
    ).replace(queryParameters: queryParameters);
    final encodedBody = body == null ? null : jsonEncode(body);
    final request = http.Request(method, uri)
      ..headers.addAll(await _getHeaders())
      ..followRedirects = false;
    if (encodedBody != null) request.body = encodedBody;

    final response = await http.Response.fromStream(
      await _httpClient.send(request).timeout(const Duration(seconds: 40)),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = 'La solicitud al servicio falló.';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['error'] is String) {
          message = decoded['error'] as String;
        }
      } on FormatException {
        if (response.body.trim().isNotEmpty) {
          message = response.body.trim().substring(
            0,
            response.body.trim().length.clamp(0, 240),
          );
        }
      }
      throw ApiServiceException(message, statusCode: response.statusCode);
    }
    if (response.statusCode == 204 || response.body.isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const ApiServiceException(
        'El servicio devolvió una respuesta con formato inválido.',
      );
    }
    return decoded;
  }

  // =========================================================================
  // CLIENTE HTTP COMÚN PARA LAS PETICIONES DE LA API
  // =========================================================================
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
      response = await _httpClient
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

  @visibleForTesting
  static set httpClient(http.Client client) {
    _httpClient.close();
    _httpClient = _AuthenticatedClient(client);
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
      final res = await _httpClient
          .post(
            Uri.parse(url),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'email': email, 'password': password}),
          )
          .timeout(const Duration(seconds: 40));

      log('Login HTTP ${res.statusCode}');
      if (res.statusCode == 200) {
        return await _saveAuthTokens(res.body);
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
      final res = await _httpClient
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

      log('Register HTTP ${res.statusCode}');
      if (res.statusCode == 201) {
        return await _saveAuthTokens(res.body);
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
      final res = await _httpClient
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

      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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
      final res = await _httpClient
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

class _AuthenticatedClient extends http.BaseClient {
  _AuthenticatedClient(this._inner);

  final http.Client _inner;
  Future<bool>? _refreshInProgress;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!_requiresAuthentication(request.url)) {
      return _inner.send(request);
    }

    final retryRequest = _copyRequest(request);
    await _setAccessToken(request);
    final response = await _inner.send(request);
    if (response.statusCode != 401) return response;
    final responseBody = await response.stream.toBytes();

    if (!await _refreshTokens()) {
      await ApiService._clearTokens(notify: true);
      return http.StreamedResponse(
        Stream.value(responseBody),
        response.statusCode,
        contentLength: responseBody.length,
        request: response.request,
        headers: response.headers,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    }

    await _setAccessToken(retryRequest);
    final retryResponse = await _inner.send(retryRequest);
    if (retryResponse.statusCode == 401) {
      await ApiService._clearTokens(notify: true);
    }
    return retryResponse;
  }

  Future<void> _setAccessToken(http.BaseRequest request) async {
    request.headers.removeWhere(
      (key, _) => key.toLowerCase() == 'x-access-token',
    );
    final token = await ApiService.getToken();
    if (token != null && token.isNotEmpty) {
      request.headers['x-access-token'] = token;
    }
  }

  bool _requiresAuthentication(Uri uri) {
    final baseUri = Uri.parse(ApiService.baseUrl);
    if (uri.origin != baseUri.origin) return false;
    final path = uri.path;
    final basePath = baseUri.path;
    if (path.startsWith('$basePath/bnk/')) {
      return !{
        '$basePath/bnk/auth/login',
        '$basePath/bnk/auth/register',
        '$basePath/bnk/auth/refresh',
        '$basePath/bnk/auth/logout',
      }.contains(path);
    }
    return path.startsWith('$basePath/finance/') ||
        path.startsWith('$basePath/v1/finance/') ||
        path == '$basePath/v1/households' ||
        path.startsWith('$basePath/v1/households/') ||
        path == '$basePath/groq/chat/completions';
  }

  http.Request _copyRequest(http.BaseRequest original) {
    if (original is! http.Request) {
      throw StateError('No se puede reintentar este tipo de petición HTTP.');
    }
    return http.Request(original.method, original.url)
      ..headers.addAll(original.headers)
      ..bodyBytes = original.bodyBytes
      ..encoding = original.encoding
      ..followRedirects = original.followRedirects
      ..maxRedirects = original.maxRedirects
      ..persistentConnection = original.persistentConnection;
  }

  Future<bool> _refreshTokens() {
    final pendingRefresh = _refreshInProgress;
    if (pendingRefresh != null) return pendingRefresh;
    final refresh = _performRefresh();
    _refreshInProgress = refresh;
    return refresh.whenComplete(() {
      if (identical(_refreshInProgress, refresh)) {
        _refreshInProgress = null;
      }
    });
  }

  Future<bool> _performRefresh() async {
    try {
      final refreshToken = await ApiService.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) return false;
      final response = await _inner
          .post(
            Uri.parse('${ApiService.baseUrl}/bnk/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refreshToken': refreshToken}),
          )
          .timeout(const Duration(seconds: 40));
      if (response.statusCode != 200) {
        ApiService.log('Refresh HTTP ${response.statusCode}');
        return false;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        ApiService.log('La respuesta de refresh no tiene un formato válido.');
        return false;
      }
      final accessToken = ApiService._accessTokenFrom(decoded);
      final rotatedRefreshToken = decoded['refreshToken'];
      if (accessToken is! String ||
          accessToken.trim().isEmpty ||
          rotatedRefreshToken is! String ||
          rotatedRefreshToken.trim().isEmpty) {
        ApiService.log('La respuesta de refresh no incluyó ambos tokens.');
        return false;
      }
      await ApiService.saveTokens(
        accessToken: accessToken,
        refreshToken: rotatedRefreshToken,
      );
      return true;
    } catch (error) {
      ApiService.log('Error al renovar la sesión: $error');
      return false;
    }
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}

class ApiServiceException implements Exception {
  final String message;
  final int? statusCode;

  const ApiServiceException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

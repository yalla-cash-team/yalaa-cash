import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:yalla_cash_core/src/config/yalla_cash_environment.dart';
import 'package:yalla_cash_core/src/core/failure.dart';
import 'package:yalla_cash_core/src/data/auth_token_store.dart';

class YallaCashApiClient {
  YallaCashApiClient({
    required YallaCashEnvironment environment,
    required AuthTokenStore tokenStore,
    http.Client? httpClient,
  })  : _environment = environment,
        _tokenStore = tokenStore,
        _httpClient = httpClient ?? http.Client();

  final YallaCashEnvironment _environment;
  final AuthTokenStore _tokenStore;
  final http.Client _httpClient;
  AuthTokens? _memoryTokens;

  Future<AuthTokens?> get tokens async {
    if (_memoryTokens != null) return _memoryTokens;
    _memoryTokens = await _tokenStore.read();
    return _memoryTokens;
  }

  Future<bool> hasSavedSession() async {
    final saved = await tokens;
    return saved != null &&
        (saved.accessToken.isNotEmpty || saved.refreshToken.isNotEmpty);
  }

  Future<void> saveTokens(AuthTokens tokens) async {
    _memoryTokens = tokens;
    await _tokenStore.write(tokens);
  }

  Future<void> clearTokens() async {
    _memoryTokens = null;
    await _tokenStore.clear();
  }

  Future<Object?> get(
    String path, {
    Map<String, Object?>? query,
    bool authenticated = true,
  }) =>
      _send(
        'GET',
        path,
        query: query,
        authenticated: authenticated,
      );

  Future<Object?> post(
    String path, {
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    bool authenticated = true,
  }) =>
      _send(
        'POST',
        path,
        body: body,
        query: query,
        authenticated: authenticated,
      );

  Future<Object?> patch(
    String path, {
    Map<String, Object?>? body,
    bool authenticated = true,
  }) =>
      _send(
        'PATCH',
        path,
        body: body,
        authenticated: authenticated,
      );

  Future<Object?> put(
    String path, {
    Map<String, Object?>? body,
  }) =>
      _send('PUT', path, body: body);

  Future<Object?> delete(String path, {Map<String, Object?>? query}) =>
      _send('DELETE', path, query: query);

  /// Downloads a binary resource, such as the admin offer-image preview.
  ///
  /// Uses the same bearer token and the same single refresh-and-retry as JSON
  /// requests. The token is sent only in the Authorization header, never in
  /// the URL. The bytes go back to the caller and are not written to disk.
  /// Non-2xx responses throw a [YallaCashFailure], just like JSON requests.
  Future<ApiBinaryResponse> getBytes(
    String path, {
    Map<String, Object?>? query,
    bool authenticated = true,
  }) async {
    final response = await _execute(
      'GET',
      path,
      query: query,
      authenticated: authenticated,
      binary: true,
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final contentType = response.headers['content-type'];
      return (
        bytes: response.bodyBytes,
        contentType: contentType?.split(';').first.trim().toLowerCase(),
      );
    }
    throw _binaryFailure(response);
  }

  /// Absolute URL for a server-relative path such as `/stores/1/logo?v=2`.
  /// Full URLs (legacy product, banner or CDN links) are returned unchanged.
  Uri resolveUrl(String path) {
    final parsed = Uri.parse(path);
    if (parsed.hasScheme) return parsed;
    return _uri(parsed.path, parsed.queryParameters);
  }

  /// In-flight refresh-token rotation. Guarantees exactly ONE active
  /// `/auth/refresh` request per API client at any time: concurrent
  /// requests that hit a 401 all await the SAME refresh Future instead of
  /// racing each other with the same single-use refresh token.
  Future<bool>? _refreshInFlight;

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    bool authenticated = true,
  }) async =>
      _decodeResponse(await _execute(
        method,
        path,
        body: body,
        query: query,
        authenticated: authenticated,
      ));

  /// Sends one request with auth, timeout and network-error handling, plus a
  /// single retry after a shared token refresh on 401. Returns the raw
  /// response; [_send] decodes JSON and [getBytes] keeps the bytes.
  Future<http.Response> _execute(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, Object?>? query,
    bool authenticated = true,
    bool retryOnUnauthorized = true,
    bool binary = false,
  }) async {
    final request = http.Request(method, _uri(path, query));
    if (binary) {
      request.headers['accept'] = '*/*';
    } else {
      request.headers['accept'] = 'application/json';
      request.headers['content-type'] = 'application/json';
    }

    if (authenticated) {
      final saved = await tokens;
      if (saved?.accessToken case final token?) {
        request.headers['authorization'] = 'Bearer $token';
      }
    }

    if (body != null) request.body = jsonEncode(body);

    try {
      final streamed =
          await _httpClient.send(request).timeout(_environment.apiTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode == 401 && authenticated && retryOnUnauthorized) {
        final refreshed = await _refreshToken();
        if (refreshed) {
          // Re-read the latest tokens: the shared refresh attempt may have
          // completed while this request was waiting on it.
          return await _execute(
            method,
            path,
            body: body,
            query: query,
            authenticated: authenticated,
            retryOnUnauthorized: false,
            binary: binary,
          );
        }
      }
      return response;
    } on TimeoutException {
      throw const YallaCashFailure(
        code: 'request_timeout',
        message: 'انتهت مهلة الاتصال بالخادم.',
      );
    } on SocketException {
      throw const YallaCashFailure(
        code: 'network_unavailable',
        message: 'تعذر الاتصال بالخادم. تحقق من اتصال الإنترنت.',
      );
    } on http.ClientException catch (error) {
      throw YallaCashFailure(
        code: 'network_error',
        message: error.message,
        details: error,
      );
    }
  }

  Future<bool> _refreshToken() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;

    final attempt = _performRefresh();
    _refreshInFlight = attempt;
    attempt.whenComplete(() {
      if (identical(_refreshInFlight, attempt)) {
        _refreshInFlight = null;
      }
      // Callers await [attempt] itself; this copy must not report its error.
    }).ignore();
    return attempt;
  }

  /// Answers that mean the refresh token itself was refused. Anything else
  /// (no connection, timeout, busy or restarting server, rate limit) says
  /// nothing about the session.
  static const _refusedRefresh = {400, 401, 403};

  /// True with a new token pair; false when the server refused the saved
  /// session, which is then cleared. A temporary problem throws and KEEPS the
  /// session, so nobody has to sign in again because of a bad connection.
  Future<bool> _performRefresh() async {
    final stopwatch = Stopwatch()..start();
    final saved = await tokens;
    if (saved == null) return false;
    try {
      final response = await post(
        '/auth/refresh',
        body: {'refreshToken': saved.refreshToken},
        authenticated: false,
      );
      final json = apiMap(response);
      final newTokens = _tokensFromAuthResponse(json);
      // Persist the rotated pair BEFORE returning so every waiter retries
      // with the fresh access token.
      await saveTokens(newTokens);
      if (kDebugMode) {
        debugPrint(
          'CUSTOMER_STARTUP token_refresh_ms=${stopwatch.elapsedMilliseconds}',
        );
      }
      return true;
    } on Object catch (error) {
      if (error is! YallaCashFailure) {
        // An unusable answer, such as a proxy's or captive portal's page.
        throw YallaCashFailure(
          code: 'network_error',
          message: 'تعذر الاتصال بالخادم.',
          details: error,
        );
      }
      if (!_refusedRefresh.contains(error.statusCode)) rethrow;
      // Only THIS owner of the attempt clears the stored session, exactly
      // once, and only if it is still the refused one; concurrent waiters
      // observe `false` and let their original 401 surface to the caller.
      if (_memoryTokens?.refreshToken == saved.refreshToken) {
        await clearTokens();
      }
      if (kDebugMode) {
        debugPrint(
          'CUSTOMER_STARTUP token_refresh_failed_ms=${stopwatch.elapsedMilliseconds}',
        );
      }
      return false;
    }
  }

  Object? _decodeResponse(http.Response response) {
    final raw =
        response.bodyBytes.isEmpty ? '' : utf8.decode(response.bodyBytes);
    final decoded = raw.isEmpty ? null : jsonDecode(raw);
    if (response.statusCode >= 200 && response.statusCode < 300) return decoded;

    if (decoded is Map<String, Object?>) {
      throw YallaCashFailure(
        statusCode: response.statusCode,
        code: decoded['code']?.toString() ?? 'request_failed',
        message: decoded['message']?.toString() ?? 'فشل الطلب.',
        details: decoded['details'],
      );
    }

    throw YallaCashFailure(
      statusCode: response.statusCode,
      code: 'request_failed',
      message: 'فشل الطلب.',
      details: raw,
    );
  }

  /// Error from a binary request. The body is normally the API's JSON error,
  /// but it is decoded defensively because it is not guaranteed to be JSON.
  YallaCashFailure _binaryFailure(http.Response response) {
    Object? decoded;
    try {
      decoded = response.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      decoded = null;
    }
    if (decoded is Map) {
      return YallaCashFailure(
        statusCode: response.statusCode,
        code: decoded['code']?.toString() ?? 'request_failed',
        message: decoded['message']?.toString() ?? 'فشل الطلب.',
        details: decoded['details'],
      );
    }
    return YallaCashFailure(
      statusCode: response.statusCode,
      code: 'request_failed',
      message: 'فشل الطلب.',
    );
  }

  Uri _uri(String path, Map<String, Object?>? query) {
    final base = _environment.apiBaseUrl;
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final childPath = path.startsWith('/') ? path : '/$path';
    final queryParameters = <String, String>{};
    query?.forEach((key, value) {
      if (value != null) queryParameters[key] = value.toString();
    });
    return base.replace(
      path: '$basePath$childPath',
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
  }
}

/// Body and media type (lower-case, parameters removed) of a binary response.
typedef ApiBinaryResponse = ({Uint8List bytes, String? contentType});

Map<String, Object?> apiMap(Object? value) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) return value.cast<String, Object?>();
  throw const YallaCashFailure(
    code: 'invalid_response',
    message: 'استجابة الخادم غير متوقعة.',
  );
}

List<Map<String, Object?>> apiItems(Object? value) {
  final map = apiMap(value);
  final items = map['items'];
  if (items is List) {
    return items.map((item) => apiMap(item)).toList(growable: false);
  }
  throw const YallaCashFailure(
    code: 'invalid_response',
    message: 'استجابة الخادم لا تحتوي على قائمة صالحة.',
  );
}

AuthTokens authTokensFromResponse(Map<String, Object?> json) =>
    _tokensFromAuthResponse(json);

AuthTokens _tokensFromAuthResponse(Map<String, Object?> json) {
  final expires = json['expiresInSeconds'] as int? ?? 900;
  return AuthTokens(
    accessToken: json['accessToken']! as String,
    refreshToken: json['refreshToken']! as String,
    expiresAt: DateTime.now().add(Duration(seconds: expires)),
  );
}

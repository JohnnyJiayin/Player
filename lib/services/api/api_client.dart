import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/auth_user.dart';
import 'token_store.dart';

/// 接口返回的错误（接口约定 6.1）。[message] 是可以直接显示给用户的中文。
class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.retryAfter,
  });

  /// 网络不通、超时等，没有拿到响应。
  const ApiException.network()
      : statusCode = 0,
        code = 'network_error',
        message = '网络连接失败，请检查网络后重试',
        retryAfter = null;

  final int statusCode;
  final String code;
  final String message;
  final Duration? retryAfter;

  bool get isNetworkError => statusCode == 0;

  @override
  String toString() => 'ApiException($statusCode $code: $message)';
}

/// 调后端接口（前缀 /api/v1）。
///
/// - 自动带访问令牌
/// - 收到 401 时刷新一次再重试；多个请求同时 401 只刷新一次
/// - 刷新失败（刷新令牌无效）就清掉登录状态（L-05）；网络错误不算刷新失败，令牌保留
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required TokenStore tokenStore,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 15),
  })  : _tokens = tokenStore,
        _http = httpClient ?? http.Client();

  /// 例如 http://10.0.2.2:8000（不含 /api/v1）。
  final Uri baseUrl;
  final Duration timeout;
  final TokenStore _tokens;
  final http.Client _http;

  StoredSession? _session;
  Future<bool>? _refreshing;
  final _sessionController = StreamController<StoredSession?>.broadcast();

  StoredSession? get session => _session;

  /// 登录状态变化：登录、刷新后账号信息变化、退出或刷新失败（null）。
  Stream<StoredSession?> get sessionStream => _sessionController.stream;

  /// 从安全存储读取上次的登录状态。
  Future<void> restore() async {
    _session = await _tokens.read();
    if (_session != null) _sessionController.add(_session);
  }

  Future<void> setSession(StoredSession session) async {
    _session = session;
    await _tokens.write(session);
    _sessionController.add(session);
  }

  Future<void> clearSession() async {
    final had = _session != null;
    _session = null;
    await _tokens.clear();
    if (had) _sessionController.add(null);
  }

  /// 把登录接口的返回保存为当前登录状态，返回账号。
  Future<AuthUser> saveLoginResult(Map<String, dynamic> json) async {
    final user = AuthUser.fromJson(json['user'] as Map<String, dynamic>);
    await setSession(StoredSession(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String,
      user: user,
    ));
    return user;
  }

  Uri apiUri(String path, [Map<String, String>? query]) {
    final base = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(
      path: '$base/api/v1$path',
      queryParameters: query == null || query.isEmpty ? null : query,
    );
  }

  /// WebSocket 地址：http → ws，https → wss。
  Uri webSocketUri(String path, String accessToken) {
    final uri = apiUri(path, {'token': accessToken});
    return uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
  }

  Future<dynamic> get(String path, {Map<String, String>? query, bool auth = true}) =>
      send('GET', path, query: query, auth: auth);

  Future<dynamic> post(String path, {Object? body, bool auth = true}) =>
      send('POST', path, body: body, auth: auth);

  /// 发请求，返回解析后的 JSON（204 返回 null）。失败抛 [ApiException]。
  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool auth = true,
  }) async {
    final usedToken = auth ? _session?.accessToken : null;
    if (auth && usedToken == null) throw _unauthorized();

    var response = await _raw(method, path, body: body, query: query, token: usedToken);
    if (auth && response.statusCode == 401) {
      // 别的请求已经刷新过，直接用新令牌重试；否则刷新一次。
      final current = _session?.accessToken;
      final ok = current != null && current != usedToken ? true : await refresh();
      final retryToken = _session?.accessToken;
      if (!ok || retryToken == null) throw _unauthorized();
      response = await _raw(method, path, body: body, query: query, token: retryToken);
      if (response.statusCode == 401) {
        await clearSession();
        throw _unauthorized();
      }
    }
    return _decode(response);
  }

  /// 用刷新令牌换新令牌。同时调用只会真正刷新一次。
  /// 返回 false 表示刷新令牌无效（已清掉登录状态）；网络错误时抛 [ApiException]。
  Future<bool> refresh() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  Future<bool> _doRefresh() async {
    final current = _session;
    if (current == null) return false;
    final response = await _raw('POST', '/auth/refresh',
        body: {'refresh_token': current.refreshToken});
    if (response.statusCode == 200) {
      await saveLoginResult(jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>);
      return true;
    }
    if (response.statusCode == 401) {
      await clearSession();
      return false;
    }
    throw _errorOf(response);
  }

  Future<http.Response> _raw(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    String? token,
  }) async {
    final request = http.Request(method, apiUri(path, query));
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }
    try {
      final streamed = await _http.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed).timeout(timeout);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException.network();
    }
  }

  dynamic _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.statusCode == 204 || response.bodyBytes.isEmpty) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    }
    throw _errorOf(response);
  }

  ApiException _errorOf(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final error = json['error'] as Map<String, dynamic>;
      final retry = error['retry_after'];
      return ApiException(
        statusCode: response.statusCode,
        code: error['code'] as String,
        message: error['message'] as String,
        retryAfter: retry is int ? Duration(seconds: retry) : null,
      );
    } catch (_) {
      return ApiException(
        statusCode: response.statusCode,
        code: 'http_${response.statusCode}',
        message: '服务器出错了，请稍后再试',
      );
    }
  }

  ApiException _unauthorized() =>
      const ApiException(statusCode: 401, code: 'unauthorized', message: '登录已过期，请重新登录');

  void dispose() {
    _sessionController.close();
    _http.close();
  }
}

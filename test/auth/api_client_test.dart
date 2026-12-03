import 'dart:async';

import 'package:bt_remote/services/api/api_client.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'api_test_helpers.dart';

void main() {
  late InMemoryTokenStore store;

  setUp(() => store = InMemoryTokenStore(session('a1', 'r1')));

  Future<ApiClient> clientWith(Future<http.Response> Function(http.Request) handler) async {
    final c = ApiClient(
      baseUrl: Uri.parse('http://api.test'),
      tokenStore: store,
      httpClient: MockClient(handler),
    );
    await c.restore();
    return c;
  }

  test('地址带 /api/v1 前缀；WebSocket 地址按 http/https 换成 ws/wss', () {
    final c = ApiClient(baseUrl: Uri.parse('https://example.com/'), tokenStore: store);
    expect(c.apiUri('/me').toString(), 'https://example.com/api/v1/me');
    expect(c.webSocketUri('/ws', 'tok').toString(), 'wss://example.com/api/v1/ws?token=tok');
    final local = ApiClient(baseUrl: Uri.parse('http://10.0.2.2:8000'), tokenStore: store);
    expect(local.webSocketUri('/ws', 't').toString(), 'ws://10.0.2.2:8000/api/v1/ws?token=t');
  });

  test('请求带访问令牌', () async {
    late http.Request seen;
    final c = await clientWith((r) async {
      seen = r;
      return jsonResponse({'id': 'x'});
    });
    final json = await c.get('/me');
    expect(json, {'id': 'x'});
    expect(seen.headers['Authorization'], 'Bearer a1');
    expect(seen.url.path, '/api/v1/me');
  });

  test('401 时刷新一次再重试，新令牌存进安全存储', () async {
    final log = <String>[];
    final c = await clientWith((r) async {
      log.add('${r.url.path} ${r.headers['Authorization'] ?? ''}');
      if (r.url.path.endsWith('/auth/refresh')) {
        expect(bodyOf(r), {'refresh_token': 'r1'});
        return jsonResponse(loginJson('a2', 'r2'));
      }
      return r.headers['Authorization'] == 'Bearer a2'
          ? jsonResponse({'ok': true})
          : errorResponse(401, 'unauthorized', '登录已过期，请重新登录');
    });

    expect(await c.get('/me'), {'ok': true});
    expect(log, ['/api/v1/me Bearer a1', '/api/v1/auth/refresh ', '/api/v1/me Bearer a2']);
    expect(store.session!.accessToken, 'a2');
    expect(store.session!.refreshToken, 'r2');
  });

  test('多个请求同时 401 只刷新一次', () async {
    var refreshes = 0;
    final gate = Completer<void>();
    final c = await clientWith((r) async {
      if (r.url.path.endsWith('/auth/refresh')) {
        refreshes++;
        await gate.future;
        return jsonResponse(loginJson('a2', 'r2'));
      }
      return r.headers['Authorization'] == 'Bearer a2'
          ? jsonResponse({'path': r.url.path})
          : errorResponse(401, 'unauthorized', '登录已过期，请重新登录');
    });

    final futures = [c.get('/one'), c.get('/two'), c.get('/three')];
    await Future<void>.delayed(const Duration(milliseconds: 10));
    gate.complete();
    final results = await Future.wait(futures);
    expect(refreshes, 1);
    expect(results.map((r) => (r as Map)['path']),
        ['/api/v1/one', '/api/v1/two', '/api/v1/three']);
  });

  test('刷新令牌无效时清掉登录状态并通知', () async {
    final c = await clientWith((r) async => r.url.path.endsWith('/auth/refresh')
        ? errorResponse(401, 'invalid_refresh_token', '登录已过期，请重新登录')
        : errorResponse(401, 'unauthorized', '登录已过期，请重新登录'));
    final events = <Object?>[];
    c.sessionStream.listen(events.add);

    await expectLater(
      c.get('/me'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
    );
    expect(c.session, isNull);
    expect(store.session, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(events, [null]);
  });

  test('刷新时网络不通：保留登录状态（只有刷新失败才算退出）', () async {
    final c = await clientWith((r) async {
      if (r.url.path.endsWith('/auth/refresh')) throw http.ClientException('offline');
      return errorResponse(401, 'unauthorized', '登录已过期，请重新登录');
    });
    await expectLater(
      c.get('/me'),
      throwsA(isA<ApiException>().having((e) => e.isNetworkError, 'network', isTrue)),
    );
    expect(c.session, isNotNull);
    expect(store.session!.refreshToken, 'r1');
  });

  test('解析统一错误格式，带 retry_after', () async {
    final c = await clientWith(
        (r) async => errorResponse(429, 'sms_rate_limited', '发送太频繁，请稍后再试', retryAfter: 37));
    await expectLater(
      c.post('/auth/sms/send', body: {'phone': '13800000000'}, auth: false),
      throwsA(isA<ApiException>()
          .having((e) => e.code, 'code', 'sms_rate_limited')
          .having((e) => e.message, 'message', '发送太频繁，请稍后再试')
          .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 37))),
    );
  });

  test('不认识的错误响应给出通用中文提示', () async {
    final c = await clientWith((r) async => http.Response('<html>bad gateway</html>', 502));
    await expectLater(
      c.get('/me'),
      throwsA(isA<ApiException>()
          .having((e) => e.statusCode, 'statusCode', 502)
          .having((e) => e.message, 'message', '服务器出错了，请稍后再试')),
    );
  });

  test('204 返回 null', () async {
    final c = await clientWith((r) async => http.Response('', 204));
    expect(await c.post('/auth/logout', body: {'refresh_token': 'r1'}, auth: false), isNull);
  });

  test('没登录时调需要登录的接口直接 401，不发请求', () async {
    store.session = null;
    var sent = 0;
    final c = await clientWith((r) async {
      sent++;
      return jsonResponse({});
    });
    await expectLater(c.get('/me'), throwsA(isA<ApiException>()));
    expect(sent, 0);
  });
}

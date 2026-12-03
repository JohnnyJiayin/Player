import 'dart:convert';

import 'package:bt_remote/services/api/api_auth_service.dart';
import 'package:bt_remote/services/api/api_client.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:bt_remote/services/auth_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'api_test_helpers.dart';
import 'fakes.dart';

void main() {
  late InMemoryTokenStore store;
  late FakeAppleProvider apple;
  late List<http.Request> requests;

  setUp(() {
    store = InMemoryTokenStore();
    apple = FakeAppleProvider();
    requests = [];
  });

  ApiAuthService serviceWith(Future<http.Response> Function(http.Request) handler) {
    final client = ApiClient(
      baseUrl: Uri.parse('http://api.test'),
      tokenStore: store,
      httpClient: MockClient((r) {
        requests.add(r);
        return handler(r);
      }),
    );
    return ApiAuthService(client, apple);
  }

  test('启动时从安全存储恢复登录状态（L-05）', () async {
    store.session = session('a1', 'r1');
    final s = serviceWith((r) async => jsonResponse({}));
    final events = <Object?>[];
    s.userStream.listen(events.add);
    await s.ready;
    expect(s.isSignedIn, isTrue);
    expect(s.currentUser, testUser);
    await Future<void>.delayed(Duration.zero);
    expect(events, [testUser]);
  });

  test('发验证码：手机号不合法时本地就拦下', () async {
    final s = serviceWith((r) async => http.Response('', 204));
    await s.ready;
    await expectLater(s.sendSmsCode('1234'),
        throwsA(isA<AuthException>().having((e) => e.code, 'code', 'invalid_phone')));
    expect(requests, isEmpty);
    await s.sendSmsCode(' 13800000000 ');
    expect(requests.single.url.path, '/api/v1/auth/sms/send');
    expect(bodyOf(requests.single), {'phone': '13800000000'});
  });

  test('发验证码被限流：AuthException 带 retryAfter', () async {
    final s = serviceWith((r) async =>
        errorResponse(429, 'sms_rate_limited', '发送太频繁，请稍后再试', retryAfter: 55));
    await s.ready;
    await expectLater(
      s.sendSmsCode('13800000000'),
      throwsA(isA<AuthException>()
          .having((e) => e.message, 'message', '发送太频繁，请稍后再试')
          .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 55))),
    );
  });

  test('短信登录成功：保存令牌并通知已登录', () async {
    final s = serviceWith((r) async => jsonResponse(loginJson('a1', 'r1')));
    await s.ready;
    final events = <Object?>[];
    s.userStream.listen(events.add);

    final user = await s.loginWithSms('13800000000', '123456');
    expect(user, testUser);
    expect(bodyOf(requests.single), {'phone': '13800000000', 'code': '123456'});
    expect(requests.single.headers.containsKey('Authorization'), isFalse);
    expect(store.session!.refreshToken, 'r1');
    await Future<void>.delayed(Duration.zero);
    expect(events, [testUser]);
  });

  test('验证码错误：中文提示', () async {
    final s = serviceWith((r) async => errorResponse(400, 'invalid_code', '验证码不正确'));
    await s.ready;
    await expectLater(
      s.loginWithSms('13800000000', '000000'),
      throwsA(isA<AuthException>().having((e) => e.message, 'message', '验证码不正确')),
    );
    expect(s.isSignedIn, isFalse);
  });

  test('Apple 登录：给 Apple 的是 SHA-256(nonce)，给后端的是原始 nonce', () async {
    final s = serviceWith((r) async => jsonResponse(loginJson('a1', 'r1')));
    await s.ready;
    await s.loginWithApple();

    final body = bodyOf(requests.single);
    expect(requests.single.url.path, '/api/v1/auth/apple/login');
    expect(body['identity_token'], 'apple.jwt');
    expect(body['display_name'], '张三');
    final raw = body['nonce'] as String;
    expect(raw.length, greaterThanOrEqualTo(32));
    expect(apple.hashedNonce, sha256.convert(utf8.encode(raw)).toString());
  });

  test('Apple 登录取消：抛 AuthCancelled，不调后端', () async {
    apple.error = const AuthCancelled();
    final s = serviceWith((r) async => jsonResponse(loginJson('a1', 'r1')));
    await s.ready;
    await expectLater(s.loginWithApple(), throwsA(isA<AuthCancelled>()));
    expect(requests, isEmpty);
  });

  test('退出登录：通知后端撤销刷新令牌并清掉本机令牌；后端失败也照样退出', () async {
    store.session = session('a1', 'r1');
    final s = serviceWith((r) async => errorResponse(500, 'internal_error', '服务器出错了'));
    await s.ready;
    await s.logout();
    expect(requests.single.url.path, '/api/v1/auth/logout');
    expect(bodyOf(requests.single), {'refresh_token': 'r1'});
    expect(s.isSignedIn, isFalse);
    expect(store.session, isNull);
  });
}

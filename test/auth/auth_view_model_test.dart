import 'package:bt_remote/services/auth_service.dart';
import 'package:bt_remote/viewmodels/auth_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late FakeAuthService auth;
  late AuthViewModel vm;

  setUp(() {
    auth = FakeAuthService();
    vm = AuthViewModel(auth, codeCooldown: const Duration(seconds: 3));
  });

  tearDown(() => vm.dispose());

  test('手机号不合法时不能获取验证码', () {
    vm.setPhone('12345');
    expect(vm.canSendCode, isFalse);
    vm.setPhone('23800000000');
    expect(vm.canSendCode, isFalse);
    vm.setPhone('13800000000');
    expect(vm.canSendCode, isTrue);
  });

  testWidgets('获取验证码后倒计时，倒计时内不能再获取', (tester) async {
    vm.setPhone('13800000000');
    final r = await vm.sendCode();
    expect(r.ok, isTrue);
    expect(auth.calls, ['send:13800000000']);
    expect(vm.secondsLeft, 3);
    expect(vm.canSendCode, isFalse);

    await tester.pump(const Duration(seconds: 1));
    expect(vm.secondsLeft, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(vm.secondsLeft, 0);
    expect(vm.canSendCode, isTrue);
  });

  testWidgets('被限流时按服务端的 retry_after 倒计时', (tester) async {
    auth.sendError = const AuthException('发送太频繁，请稍后再试',
        code: 'sms_rate_limited', retryAfter: Duration(seconds: 42));
    vm.setPhone('13800000000');
    final r = await vm.sendCode();
    expect(r.ok, isFalse);
    expect(r.message, '发送太频繁，请稍后再试');
    expect(vm.secondsLeft, 42);
    vm.dispose();
    vm = AuthViewModel(auth);
  });

  test('没勾选协议时登录给出提示，不调用登录接口', () async {
    vm
      ..setPhone('13800000000')
      ..setCode('123456');
    final r = await vm.loginWithSms();
    expect(r.ok, isFalse);
    expect(r.message, AuthViewModel.agreementRequiredMessage);
    final a = await vm.loginWithApple();
    expect(a.message, AuthViewModel.agreementRequiredMessage);
    expect(auth.calls, isEmpty);
  });

  test('验证码不是 6 位数字时不能提交', () {
    vm
      ..setPhone('13800000000')
      ..setCode('12345')
      ..setAgreed(true);
    expect(vm.canSubmitSms, isFalse);
    vm.setCode('123456');
    expect(vm.canSubmitSms, isTrue);
  });

  test('短信登录成功后变成已登录', () async {
    vm
      ..setPhone('13800000000')
      ..setCode('123456')
      ..setAgreed(true);
    final r = await vm.loginWithSms();
    expect(r.ok, isTrue);
    expect(auth.calls, ['sms:13800000000:123456']);
    await Future<void>.delayed(Duration.zero);
    expect(vm.isSignedIn, isTrue);
  });

  test('登录失败返回中文提示', () async {
    auth.loginError = const AuthException('验证码不正确', code: 'invalid_code');
    vm
      ..setPhone('13800000000')
      ..setCode('000000')
      ..setAgreed(true);
    final r = await vm.loginWithSms();
    expect(r.ok, isFalse);
    expect(r.message, '验证码不正确');
    expect(vm.isLoggingIn, isFalse);
    expect(vm.isSignedIn, isFalse);
  });

  test('取消 Apple 登录不提示', () async {
    auth.loginError = const AuthCancelled();
    vm.setAgreed(true);
    final r = await vm.loginWithApple();
    expect(r.ok, isFalse);
    expect(r.message, isNull);
  });

  test('刷新失败（Service 通知已退出）后变成未登录', () async {
    vm
      ..setPhone('13800000000')
      ..setCode('123456')
      ..setAgreed(true);
    await vm.loginWithSms();
    await Future<void>.delayed(Duration.zero);
    expect(vm.isSignedIn, isTrue);

    auth.expire();
    await Future<void>.delayed(Duration.zero);
    expect(vm.isSignedIn, isFalse);
  });

  test('退出登录', () async {
    vm.setAgreed(true);
    await vm.loginWithApple();
    await vm.logout();
    await Future<void>.delayed(Duration.zero);
    expect(vm.isSignedIn, isFalse);
    expect(auth.calls.last, 'logout');
  });

  test('L-07 注销账号成功后变成未登录', () async {
    vm.setAgreed(true);
    await vm.loginWithApple();
    final r = await vm.deleteAccount();
    await Future<void>.delayed(Duration.zero);
    expect(r.ok, isTrue);
    expect(vm.isSignedIn, isFalse);
    expect(vm.isDeleting, isFalse);
    expect(auth.calls.last, 'delete');
  });

  test('L-07 注销失败：返回中文提示，登录状态不变', () async {
    vm.setAgreed(true);
    await vm.loginWithApple();
    await Future<void>.delayed(Duration.zero);
    auth.deleteError = const AuthException('网络连接失败，请检查网络后重试', code: 'network_error');
    final r = await vm.deleteAccount();
    expect(r.ok, isFalse);
    expect(r.message, '网络连接失败，请检查网络后重试');
    expect(vm.isSignedIn, isTrue);
    expect(vm.isDeleting, isFalse);
  });
}

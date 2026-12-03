import 'dart:async';

import '../models/auth_user.dart';
import 'auth_service.dart';

/// 不连后端时用：任意合法手机号 + 验证码 123456 登录成功。
class MockAuthService implements AuthService {
  MockAuthService({AuthUser? initialUser, this.latency = const Duration(milliseconds: 300)})
      : _user = initialUser;

  /// 演示 / 测试用的已登录用户。
  static const demoUser = AuthUser(
    id: 'mock-user',
    role: 'user',
    displayName: '演示用户',
    phoneMasked: '138****0000',
  );

  static const validCode = '123456';

  final Duration latency;
  AuthUser? _user;
  final _controller = StreamController<AuthUser?>.broadcast();

  @override
  AuthUser? get currentUser => _user;

  @override
  bool get isSignedIn => _user != null;

  @override
  Stream<AuthUser?> get userStream => _controller.stream;

  @override
  Future<void> sendSmsCode(String phone) async {
    if (!isValidPhone(phone)) {
      throw const AuthException('请输入正确的手机号', code: 'invalid_phone');
    }
    await Future<void>.delayed(latency);
  }

  @override
  Future<AuthUser> loginWithSms(String phone, String code) async {
    if (!isValidPhone(phone)) {
      throw const AuthException('请输入正确的手机号', code: 'invalid_phone');
    }
    await Future<void>.delayed(latency);
    if (code.trim() != validCode) {
      throw const AuthException('验证码不正确', code: 'invalid_code');
    }
    final p = phone.trim();
    return _signIn(AuthUser(
      id: 'mock-$p',
      role: 'user',
      displayName: '用户${p.substring(7)}',
      phoneMasked: '${p.substring(0, 3)}****${p.substring(7)}',
    ));
  }

  @override
  Future<AuthUser> loginWithApple() async {
    await Future<void>.delayed(latency);
    return _signIn(const AuthUser(id: 'mock-apple', role: 'user', displayName: 'Apple 用户'));
  }

  @override
  Future<void> logout() async {
    _user = null;
    _controller.add(null);
  }

  AuthUser _signIn(AuthUser user) {
    _user = user;
    _controller.add(user);
    return user;
  }

  @override
  void dispose() => _controller.close();
}

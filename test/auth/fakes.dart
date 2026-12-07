import 'dart:async';

import 'package:bt_remote/models/auth_user.dart';
import 'package:bt_remote/services/api/apple_credential_provider.dart';
import 'package:bt_remote/services/auth_service.dart';

/// 可编程的 AuthService：记录调用，按需抛错。
class FakeAuthService implements AuthService {
  FakeAuthService({AuthUser? user}) : _user = user;

  AuthUser? _user;
  final _controller = StreamController<AuthUser?>.broadcast();

  final List<String> calls = [];
  Object? sendError;
  Object? loginError;

  static const user = AuthUser(id: 'u1', role: 'user', displayName: '用户0000');
  static const admin = AuthUser(id: 'a1', role: 'admin', displayName: '客服');

  @override
  AuthUser? get currentUser => _user;

  @override
  bool get isSignedIn => _user != null;

  @override
  Stream<AuthUser?> get userStream => _controller.stream;

  @override
  Future<void> sendSmsCode(String phone) async {
    calls.add('send:$phone');
    if (sendError != null) throw sendError!;
  }

  @override
  Future<AuthUser> loginWithSms(String phone, String code) async {
    calls.add('sms:$phone:$code');
    if (loginError != null) throw loginError!;
    return _signIn();
  }

  @override
  Future<AuthUser> loginWithApple() async {
    calls.add('apple');
    if (loginError != null) throw loginError!;
    return _signIn();
  }

  @override
  Future<void> logout() async {
    calls.add('logout');
    _user = null;
    _controller.add(null);
  }

  Object? deleteError;

  @override
  Future<void> deleteAccount() async {
    calls.add('delete');
    if (deleteError != null) throw deleteError!;
    _user = null;
    _controller.add(null);
  }

  /// 模拟刷新令牌失效（L-05）。
  void expire() {
    _user = null;
    _controller.add(null);
  }

  AuthUser _signIn() {
    _user = user;
    _controller.add(user);
    return user;
  }

  @override
  void dispose() => _controller.close();
}

class FakeAppleProvider implements AppleCredentialProvider {
  String? hashedNonce;
  Object? error;

  @override
  Future<AppleCredential> getCredential({required String hashedNonce}) async {
    this.hashedNonce = hashedNonce;
    if (error != null) throw error!;
    return const AppleCredential(identityToken: 'apple.jwt', displayName: '张三');
  }
}

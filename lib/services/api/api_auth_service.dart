import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../models/auth_user.dart';
import '../auth_service.dart';
import 'api_client.dart';
import 'apple_credential_provider.dart';

/// 调后端登录接口（接口约定 6.2），令牌存在安全存储里（L-05）。
class ApiAuthService implements AuthService {
  ApiAuthService(this._client, this._apple, {Random? random})
      : _random = random ?? Random.secure() {
    _sub = _client.sessionStream.listen((s) => _controller.add(s?.user));
    ready = _client.restore();
  }

  final ApiClient _client;
  final AppleCredentialProvider _apple;
  final Random _random;
  late final StreamSubscription<Object?> _sub;
  final _controller = StreamController<AuthUser?>.broadcast();

  /// 从安全存储恢复登录状态完成。
  late final Future<void> ready;

  @override
  AuthUser? get currentUser => _client.session?.user;

  @override
  bool get isSignedIn => currentUser != null;

  @override
  Stream<AuthUser?> get userStream => _controller.stream;

  @override
  Future<void> sendSmsCode(String phone) async {
    if (!isValidPhone(phone)) {
      throw const AuthException('请输入正确的手机号', code: 'invalid_phone');
    }
    await _guard(() => _client.post('/auth/sms/send', body: {'phone': phone.trim()}, auth: false));
  }

  @override
  Future<AuthUser> loginWithSms(String phone, String code) async {
    final json = await _guard(() => _client.post(
          '/auth/sms/login',
          body: {'phone': phone.trim(), 'code': code.trim()},
          auth: false,
        ));
    return _client.saveLoginResult(json as Map<String, dynamic>);
  }

  @override
  Future<AuthUser> loginWithApple() async {
    final rawNonce = _newNonce();
    final hashed = sha256.convert(utf8.encode(rawNonce)).toString();
    final credential = await _apple.getCredential(hashedNonce: hashed);
    final json = await _guard(() => _client.post(
          '/auth/apple/login',
          body: {
            'identity_token': credential.identityToken,
            'nonce': rawNonce,
            if (credential.displayName != null) 'display_name': credential.displayName,
          },
          auth: false,
        ));
    return _client.saveLoginResult(json as Map<String, dynamic>);
  }

  @override
  Future<void> logout() async {
    final refresh = _client.session?.refreshToken;
    if (refresh != null) {
      try {
        await _client.post('/auth/logout', body: {'refresh_token': refresh}, auth: false);
      } on ApiException {
        // 服务端撤销失败也照样退出本机登录。
      }
    }
    await _client.clearSession();
  }

  @override
  Future<void> deleteAccount() async {
    await _guard(() => _client.send('DELETE', '/me'));
    await _client.clearSession();
  }

  String _newNonce() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<dynamic> _guard(Future<dynamic> Function() call) async {
    try {
      return await call();
    } on ApiException catch (e) {
      throw AuthException(e.message, code: e.code, retryAfter: e.retryAfter);
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    _controller.close();
  }
}

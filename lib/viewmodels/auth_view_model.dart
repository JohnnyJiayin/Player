import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/auth_user.dart';
import '../services/auth_service.dart';

/// 一次操作的结果：成功、失败（带提示）或用户取消。
@immutable
class ActionResult {
  const ActionResult.ok() : ok = true, message = null;
  const ActionResult.failed(String this.message) : ok = false;
  const ActionResult.cancelled() : ok = false, message = null;

  final bool ok;

  /// 需要提示给用户的中文；取消时为 null。
  final String? message;
}

/// 登录状态 + 登录页表单（L-01 ~ L-05）。只依赖抽象的 [AuthService]。
class AuthViewModel extends ChangeNotifier {
  AuthViewModel(this._auth, {this.codeCooldown = const Duration(seconds: 60)})
      : _user = _auth.currentUser {
    _sub = _auth.userStream.listen((u) {
      _user = u;
      notifyListeners();
    });
  }

  static const agreementRequiredMessage = '请先阅读并同意《用户协议》和《隐私政策》';

  final AuthService _auth;

  /// 获取验证码后多久才能再获取（L-02：60 秒）。
  final Duration codeCooldown;

  late final StreamSubscription<AuthUser?> _sub;
  AuthUser? _user;

  String _phone = '';
  String _code = '';
  bool _agreed = false;
  bool _isSending = false;
  bool _isLoggingIn = false;
  bool _isDeleting = false;
  int _secondsLeft = 0;
  Timer? _countdown;

  AuthUser? get user => _user;
  bool get isSignedIn => _user != null;

  String get phone => _phone;
  String get code => _code;
  bool get agreed => _agreed;
  bool get isSending => _isSending;
  bool get isLoggingIn => _isLoggingIn;

  /// 正在注销账号。
  bool get isDeleting => _isDeleting;

  /// 验证码倒计时剩余秒数；0 表示可以获取。
  int get secondsLeft => _secondsLeft;

  bool get isPhoneValid => isValidPhone(_phone);

  /// 手机号合法、不在倒计时、没在发送中，才能点“获取验证码”。
  bool get canSendCode => isPhoneValid && _secondsLeft == 0 && !_isSending;

  /// 手机号和 6 位验证码都填好才能点“登录”（协议没勾时点了会提示）。
  bool get canSubmitSms => isPhoneValid && isValidSmsCode(_code) && !_isLoggingIn;

  void setPhone(String value) => _update(() => _phone = value.trim());

  void setCode(String value) => _update(() => _code = value.trim());

  void setAgreed(bool value) => _update(() => _agreed = value);

  Future<ActionResult> sendCode() async {
    if (!canSendCode) return const ActionResult.cancelled();
    _update(() => _isSending = true);
    try {
      await _auth.sendSmsCode(_phone);
      _startCountdown(codeCooldown);
      return const ActionResult.ok();
    } on AuthException catch (e) {
      if (e.retryAfter != null) _startCountdown(e.retryAfter!);
      return ActionResult.failed(e.message);
    } finally {
      _update(() => _isSending = false);
    }
  }

  Future<ActionResult> loginWithSms() async {
    if (!_agreed) return const ActionResult.failed(agreementRequiredMessage);
    if (!canSubmitSms) return const ActionResult.cancelled();
    return _login(() => _auth.loginWithSms(_phone, _code));
  }

  Future<ActionResult> loginWithApple() async {
    if (!_agreed) return const ActionResult.failed(agreementRequiredMessage);
    if (_isLoggingIn) return const ActionResult.cancelled();
    return _login(_auth.loginWithApple);
  }

  Future<ActionResult> _login(Future<AuthUser> Function() call) async {
    _update(() => _isLoggingIn = true);
    try {
      await call();
      _code = '';
      return const ActionResult.ok();
    } on AuthCancelled {
      return const ActionResult.cancelled();
    } on AuthException catch (e) {
      return ActionResult.failed(e.message);
    } finally {
      _update(() => _isLoggingIn = false);
    }
  }

  Future<void> logout() => _auth.logout();

  /// 注销账号（L-07）。成功后变成未登录；失败时返回提示，登录状态不变。
  Future<ActionResult> deleteAccount() async {
    if (_isDeleting) return const ActionResult.cancelled();
    _update(() => _isDeleting = true);
    try {
      await _auth.deleteAccount();
      return const ActionResult.ok();
    } on AuthException catch (e) {
      return ActionResult.failed(e.message);
    } finally {
      _update(() => _isDeleting = false);
    }
  }

  void _startCountdown(Duration duration) {
    _countdown?.cancel();
    _secondsLeft = duration.inSeconds.clamp(1, 24 * 3600);
    notifyListeners();
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      _secondsLeft = _secondsLeft > 0 ? _secondsLeft - 1 : 0;
      if (_secondsLeft == 0) t.cancel();
      notifyListeners();
    });
  }

  void _update(void Function() change) {
    change();
    notifyListeners();
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _sub.cancel();
    super.dispose();
  }
}

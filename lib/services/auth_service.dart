import '../models/auth_user.dart';

/// 登录失败。[message] 是可以直接显示给用户的中文。
class AuthException implements Exception {
  const AuthException(this.message, {this.code, this.retryAfter});

  final String message;

  /// 后端错误码，例如 `sms_rate_limited`；本地校验失败时为 null。
  final String? code;

  /// 限流时还要等多久才能重试。
  final Duration? retryAfter;

  @override
  String toString() => 'AuthException($code: $message)';
}

/// 用户取消了 Apple 登录（不算错误，界面上不提示）。
class AuthCancelled implements Exception {
  const AuthCancelled();
}

/// 账号与登录。ViewModel 和 View 只依赖这个抽象类。
///
/// 只有聊天需要登录（按需登录，L-01）；遥控功能不依赖这里。
abstract class AuthService {
  /// 当前登录的账号；未登录为 null。
  AuthUser? get currentUser;

  bool get isSignedIn => currentUser != null;

  /// 登录状态变化：登录成功、退出、刷新令牌失败（L-05）。
  Stream<AuthUser?> get userStream;

  /// 获取短信验证码。手机号不合法、限流时抛 [AuthException]。
  Future<void> sendSmsCode(String phone);

  Future<AuthUser> loginWithSms(String phone, String code);

  /// Apple 登录（仅 iOS）。用户取消时抛 [AuthCancelled]。
  Future<AuthUser> loginWithApple();

  /// 退出登录（L-06）。
  Future<void> logout();

  /// 注销账号（L-07）：后端删除账号、会话和消息，不可恢复；成功后本机变成未登录。
  /// 失败时抛 [AuthException]，登录状态不变。
  Future<void> deleteAccount();

  void dispose();
}

/// 中国大陆 11 位手机号（和后端同一条规则）。
final phonePattern = RegExp(r'^1[3-9]\d{9}$');

bool isValidPhone(String phone) => phonePattern.hasMatch(phone.trim());

bool isValidSmsCode(String code) => RegExp(r'^\d{6}$').hasMatch(code.trim());

import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../auth_service.dart';

/// Apple 登录拿到的凭证。
class AppleCredential {
  const AppleCredential({required this.identityToken, this.displayName});

  final String identityToken;

  /// 只有第一次授权时 Apple 才给名字。
  final String? displayName;
}

/// 调起系统的 Apple 登录。抽出来是为了在测试里替换。
abstract class AppleCredentialProvider {
  /// [hashedNonce] 是原始 nonce 的 SHA-256（十六进制）。用户取消时抛 [AuthCancelled]。
  Future<AppleCredential> getCredential({required String hashedNonce});
}

class SignInWithAppleProvider implements AppleCredentialProvider {
  @override
  Future<AppleCredential> getCredential({required String hashedNonce}) async {
    try {
      final c = await SignInWithApple.getAppleIDCredential(
        scopes: const [AppleIDAuthorizationScopes.fullName],
        nonce: hashedNonce,
      );
      final token = c.identityToken;
      if (token == null) throw const AuthException('Apple 登录失败，请重试');
      final name = [c.familyName, c.givenName].whereType<String>().join();
      return AppleCredential(identityToken: token, displayName: name.isEmpty ? null : name);
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) throw const AuthCancelled();
      throw const AuthException('Apple 登录失败，请重试');
    }
  }
}

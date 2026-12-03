import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../models/auth_user.dart';

/// 保存在本机的登录凭证（L-05：重开 App 时恢复登录）。
@immutable
class StoredSession {
  const StoredSession({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final AuthUser user;

  StoredSession copyWith({String? accessToken, String? refreshToken, AuthUser? user}) =>
      StoredSession(
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        user: user ?? this.user,
      );

  String encode() => jsonEncode({
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'user': user.toJson(),
      });

  static StoredSession? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return StoredSession(
        accessToken: json['access_token'] as String,
        refreshToken: json['refresh_token'] as String,
        user: AuthUser.fromJson(json['user'] as Map<String, dynamic>),
      );
    } catch (_) {
      return null;
    }
  }
}

abstract class TokenStore {
  Future<StoredSession?> read();
  Future<void> write(StoredSession session);
  Future<void> clear();
}

/// iOS Keychain / Android Keystore。不保存密码，只保存令牌。
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'auth_session.v1';
  final FlutterSecureStorage _storage;

  @override
  Future<StoredSession?> read() async => StoredSession.decode(await _storage.read(key: _key));

  @override
  Future<void> write(StoredSession session) =>
      _storage.write(key: _key, value: session.encode());

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// 测试用。
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this.session]);

  StoredSession? session;

  @override
  Future<StoredSession?> read() async => session;

  @override
  Future<void> write(StoredSession s) async => session = s;

  @override
  Future<void> clear() async => session = null;
}

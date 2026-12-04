import 'package:flutter/foundation.dart';

/// 已登录的账号（接口约定 6.2 的“用户”）。
@immutable
class AuthUser {
  const AuthUser({
    required this.id,
    required this.role,
    required this.displayName,
    this.phoneMasked,
  });

  final String id;

  /// `user` 或 `admin`。
  final String role;
  final String displayName;

  /// 手机号中间 4 位打码，例如 138****0000；Apple 登录的账号为 null。
  final String? phoneMasked;

  bool get isAdmin => role == 'admin';

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: json['id'] as String,
        role: json['role'] as String,
        displayName: json['display_name'] as String,
        phoneMasked: json['phone_masked'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'display_name': displayName,
        'phone_masked': phoneMasked,
      };

  @override
  bool operator ==(Object other) =>
      other is AuthUser &&
      other.id == id &&
      other.role == role &&
      other.displayName == displayName &&
      other.phoneMasked == phoneMasked;

  @override
  int get hashCode => Object.hash(id, role, displayName, phoneMasked);
}

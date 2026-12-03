import 'dart:convert';

import 'package:bt_remote/models/auth_user.dart';
import 'package:bt_remote/services/api/token_store.dart';
import 'package:http/http.dart' as http;

const testUser = AuthUser(
  id: '7d2c0d1e-0000-4000-8000-000000000001',
  role: 'user',
  displayName: '用户0000',
  phoneMasked: '138****0000',
);

StoredSession session(String access, String refresh) =>
    StoredSession(accessToken: access, refreshToken: refresh, user: testUser);

Map<String, dynamic> loginJson(String access, String refresh) => {
      'access_token': access,
      'refresh_token': refresh,
      'expires_in': 900,
      'user': testUser.toJson(),
    };

http.Response jsonResponse(Object? body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );

http.Response errorResponse(int status, String code, String message, {int? retryAfter}) =>
    jsonResponse({
      'error': {
        'code': code,
        'message': message,
        if (retryAfter != null) 'retry_after': retryAfter,
      },
    }, status);

Map<String, dynamic> bodyOf(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

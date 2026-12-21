import 'dart:async';

import 'package:el_server/el_server.dart';

/// 校验 Authorization 中的 Bearer 凭据。可在 [verify] 中将登录用户写入上下文。
/// 不自动保存令牌；校验器抛出的异常仍由 onError 处理。
ElMiddleware bearerAuth({required FutureOr<bool> Function(String token, ElContext c) verify}) {
  final pattern = RegExp(r'^Bearer +([a-zA-Z0-9._~+/-]+=*)$', caseSensitive: false);
  return (c, next) async {
    final values = c.headers.getAll('authorization');
    final token = values.length == 1 ? pattern.firstMatch(values.single.trim())?.group(1) : null;
    if (token == null || !await verify(token, c)) {
      return c.text('Unauthorized', statusCode: 401, headers: {'www-authenticate': 'Bearer'});
    }
    return next();
  };
}

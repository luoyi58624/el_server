import 'dart:convert';
import 'dart:math';

import 'package:el_server/el_server.dart';

/// 为每次请求生成追踪 ID，并在响应中返回 X-Request-Id。
/// 仅在可信网关已覆盖外部传入的 ID 时开启 [trustHeader]。
ElMiddleware requestId({bool trustHeader = false}) {
  final random = Random.secure();
  final valid = RegExp(r'^[a-zA-Z0-9._-]{1,128}$');
  return (c, next) {
    final values = trustHeader ? c.headers.getAll('x-request-id') : const <String>[];
    final id = values.length == 1 && valid.hasMatch(values.single)
        ? values.single
        : base64Url.encode(List.generate(16, (_) => random.nextInt(256))).replaceAll('=', '');
    c.write(ElRequestId._key, id);
    c.header('x-request-id', id);
    return next();
  };
}

/// 日志及业务代码共用的请求标识。
extension ElRequestId on ElContext {
  static final _key = ElKey<String>('requestId');

  /// 未启用 requestId 中间件时为 null。
  String? get requestId => read(_key);
}

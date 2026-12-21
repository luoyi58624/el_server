import 'dart:async';

import 'package:el_server/el_server.dart';

/// 创建请求日志中间件，默认输出：
/// ```text
/// <-- GET http://localhost:8080/hello
/// --> GET http://localhost:8080/hello 200 3ms
/// ```
///
/// 可通过 [onRequest] / [onResponse] 自定义日志行为：
/// ```dart
/// final app = ElServer()..use(logger(
///   onRequest: (c) => print('req ${c.method} ${c.path}'),
///   onResponse: (c, ms) => print('res ${c.response?.statusCode} ${ms}ms'),
/// ));
/// ```
ElMiddleware logger({
  FutureOr<void> Function(ElContext c)? onRequest,
  FutureOr<void> Function(ElContext c, int durationMs)? onResponse,
}) {
  return (c, next) async {
    final watch = Stopwatch()..start();
    final id = c.requestId;
    final prefix = id == null ? '' : '[$id] ';

    if (onRequest != null) {
      await onRequest(c);
    } else {
      print('$prefix<-- ${c.method} ${c.request.uri}');
    }

    final response = await next();

    final durationMs = watch.elapsedMilliseconds;
    if (onResponse != null) {
      await onResponse(c, durationMs);
    } else {
      print('$prefix--> ${c.method} ${c.request.uri} ${c.response?.statusCode} ${durationMs}ms');
    }
    return response;
  };
}

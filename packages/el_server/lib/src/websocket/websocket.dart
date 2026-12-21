import 'dart:async';
import 'dart:io';

import 'package:el_server/el_server.dart';

import '../core/response.dart' show ElWebSocketUpgrade;

/// 在普通路由和子路由上注册 WebSocket 端点。
extension ElWebSocketRouter on ElRouter {
  /// 沿用 GET 的路由匹配和中间件。握手成功后调用 [onOpen]，由业务监听消息。
  /// 普通 HTTP 请求和无底层连接的测试请求返回 400。
  ElRouter ws(
    String path,
    FutureOr<void> Function(ElContext c, WebSocket socket) onOpen, {
    List<ElMiddleware> middleware = const [],
    ElRouteOptions? options,
  }) {
    return get(
      path,
      (c) {
        final request = c.raw;
        if (request == null || !WebSocketTransformer.isUpgradeRequest(request)) {
          return c.text('Expected WebSocket upgrade', statusCode: 400);
        }
        return ElWebSocketUpgrade((socket) => onOpen(c, socket));
      },
      middleware: middleware,
      options: options,
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:el_log/el_log.dart';

import 'body.dart';
import 'context.dart';
import 'handler.dart';
import 'http_exception.dart';
import 'request.dart';
import 'response.dart';
part 'router.dart';
part 'matcher.dart';

/// 简洁的 Hono 风格 Web 框架。
///
/// ```dart
/// final app = ElServer();
/// app.use((c, next) {
///   return next();
/// });
/// app.get('/users/:id', (c) => c.json({'id': c.param('id')}));
/// await app.serve(port: 8080);
/// ```
class ElServer extends ElRouter {
  /// 请求体上限（字节），multipart/form-data 单独配置，包含边界和各部分的头。
  ElServer({this.maxBodySize = 1 << 20, this.maxMultipartSize = 10 << 20}) {
    RangeError.checkNotNegative(maxBodySize, 'maxBodySize');
    RangeError.checkNotNegative(maxMultipartSize, 'maxMultipartSize');
  }

  final int maxBodySize;
  final int maxMultipartSize;

  /// 处理请求（无 HTTP 层，测试入口）
  ///
  /// ```dart
  /// final res = await app.handle(ElRequest('GET', Uri.parse('http://localhost/users/1')));
  /// ```
  Future<ElResponse> handle(ElRequest request) async {
    final match = _matcher.match(request.method, request.path);
    final params = match == null ? const <String, String>{} : _paramsOf(match);
    final context = ElContext(request, pathParams: params);

    try {
      return await _compose(match?.entries ?? const [], context);
    } catch (error, stack) {
      el.w(error, title: 'ElServer Error', stackTrace: stack);
      return context.text('Internal Server Error', statusCode: 500);
    }
  }

  /// 中间件在前，最后一个条目才可能是路由。
  Map<String, String> _paramsOf(_Match match) {
    final route = match.entries.last;
    if (route.method == 'ALL' || route.paramNames.isEmpty) return const {};
    return {for (var i = 0; i < route.paramNames.length; i++) route.paramNames[i]: match.captured[i]};
  }

  /// 便捷请求入口（测试友好）：传入 URL 或路径，返回响应
  ///
  /// ```dart
  /// final res = await app.request('/users/1');
  /// final res2 = await app.request('/users', method: 'POST', body: '{"name":"a"}');
  /// ```
  Future<ElResponse> request(String url, {String method = 'GET', Map<String, String>? headers, Object? body}) {
    final uri = url.startsWith('http') ? Uri.parse(url) : Uri.parse('http://localhost$url');
    return handle(ElRequest(method, uri, bodyContent: body, headers: headers));
  }

  /// 启动 HTTP 服务，返回可关闭的 [ElHttpServer]
  Future<ElHttpServer> serve({
    Object? host,
    required int port,
    SecurityContext? securityContext,
    int? backlog,
    bool shared = false,
  }) async {
    final bindHost = host ?? InternetAddress.anyIPv4;
    final server = await (securityContext == null
        ? HttpServer.bind(bindHost, port, backlog: backlog ?? 0, shared: shared)
        : HttpServer.bindSecure(bindHost, port, securityContext, backlog: backlog ?? 0, shared: shared));
    server.listen(_onRequest);
    return ElHttpServer._(server);
  }

  /// 直接执行匹配结果，不再为每次请求构造一组 handler 包装函数。
  Future<ElResponse> _compose(List<ElRouteEntry> entries, ElContext context) {
    var index = -1;

    Future<ElResponse> dispatch(int i) async {
      if (i <= index) throw StateError('ElServer Error: next() 被多次调用');
      index = i;

      ElResponse response;
      var owners = i < entries.length ? entries[i]._owners : [this];
      try {
        if (i == 0) {
          final req = context.req;
          final limit = req.mediaType == 'multipart/form-data' ? maxMultipartSize : maxBodySize;
          final length = req.headers['content-length'];
          final declaredLength = req.raw?.contentLength ?? (length == null ? null : int.tryParse(length));
          req.body.restrictTo(limit, declaredLength: declaredLength);
        }
        if (i == entries.length) {
          // 在中间件之后判断，允许 CORS 预检等先行返回。
          final allowed = _matcher.allowedMethods(context.path);
          if (allowed.isNotEmpty) {
            response = context.text('Method Not Allowed', statusCode: 405, headers: {'allow': allowed.join(', ')});
          } else {
            owners = _fallback(_Matcher._segments(context.path)) ?? [this];
            final notFound = owners.first._notFoundHandler;
            response = notFound == null ? context.notFound() : await notFound(context);
          }
        } else {
          final entry = entries[i];
          if (entry.method == 'ALL') {
            response = await (entry.handler as ElMiddleware)(context, () => dispatch(i + 1));
          } else {
            response = await (entry.handler as ElHandler)(context);
          }
        }
      } catch (error, stack) {
        response = await _handleError(error, stack, context, owners);
      }
      return context.recordResponse(response);
    }

    return dispatch(0);
  }

  /// 错误处理器自身失败时直接兜底，避免外层中间件重复调用它。
  Future<ElResponse> _handleError(Object error, StackTrace stack, ElContext context, List<ElRouter> owners) async {
    context.error = error;
    context.stackTrace = stack;
    ElErrorHandler? handler;
    for (final owner in owners) {
      handler ??= owner._errorHandler;
    }
    if (handler != null) {
      try {
        return await handler(error, context);
      } catch (failure, trace) {
        el.w(failure, title: 'ElServer onError', stackTrace: trace);
      }
    } else if (error is ElHttpException) {
      return context.text(error.message, statusCode: error.statusCode, headers: error.headers);
    }
    el.w(error, title: 'ElServer Error', stackTrace: stack);
    return context.text('Internal Server Error', statusCode: 500);
  }

  Future<void> _onRequest(HttpRequest httpRequest) async {
    final httpResponse = httpRequest.response;
    try {
      final response = await handle(ElRequest.fromHttp(httpRequest));
      httpResponse.statusCode = response.statusCode;
      for (final key in response.headers.keys) {
        httpResponse.headers.set(key, response.headers.getAll(key));
      }
      // SSE 等流式场景关闭缓冲，保证实时推送
      if ((response.headers['content-type'] ?? '').contains('text/event-stream')) {
        httpResponse.bufferOutput = false;
      }
      // 让 HttpResponse 管理流的暂停与恢复，避免手动逐块写入。
      if (httpRequest.method != 'HEAD') await httpResponse.addStream(response.read());
      await httpResponse.close();
    } catch (error, stack) {
      el.w(error, title: 'ElServer 请求处理失败', stackTrace: stack);
      try {
        httpResponse.statusCode = 500;
      } catch (_) {
        // 已发送响应头时只能关闭连接。
      }
      try {
        await httpResponse.close();
      } catch (_) {}
    }
  }
}

/// 运行中的 HTTP 服务，由 [ElServer.serve] 返回
class ElHttpServer {
  ElHttpServer._(this._server);

  final HttpServer _server;

  /// 绑定的主机地址
  String get host => _server.address.host;

  /// 监听端口
  int get port => _server.port;

  /// 关闭服务，[force] 为 true 时立即断开活动连接
  Future<void> close({bool force = false}) async {
    await _server.close(force: force);
  }
}

import 'dart:async';
import 'dart:io';

import 'package:el_log/el_log.dart';

import 'context.dart';
import 'handler.dart';
import 'http_exception.dart';
import 'request.dart';
import 'response.dart';
import 'router.dart';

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
class ElServer {
  final ElRouter _router = ElRouter();

  ElHandler? _notFoundHandler;
  ElErrorHandler? _errorHandler;

  /// 全部已注册的路由（用于 OpenAPI 生成等）
  List<ElRouteEntry> get routes => _router.routes;

  /// 注册 GET 路由。[middleware] 在前缀中间件之后按列表顺序执行，仅作用于当前路由。
  ///
  /// 路径支持参数 `:id` 与通配 `*` / `*filepath`：
  /// ```dart
  /// app.get('/users/:id', (c) => c.json({'id': c.param('id')}));
  /// app.get('/files/*', (c) => c.text('file'));
  /// ```
  ElServer get(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('GET', path, handler, middleware);

  /// 注册 POST 路由
  ElServer post(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('POST', path, handler, middleware);

  /// 注册 PUT 路由
  ElServer put(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('PUT', path, handler, middleware);

  /// 注册 DELETE 路由
  ElServer delete(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('DELETE', path, handler, middleware);

  /// 注册 PATCH 路由
  ElServer patch(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('PATCH', path, handler, middleware);

  /// 注册 HEAD 路由（未注册时 HEAD 请求自动降级为 GET）
  ElServer head(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('HEAD', path, handler, middleware);

  /// 注册 OPTIONS 路由
  ElServer options(String path, ElHandler handler, {List<ElMiddleware> middleware = const []}) =>
      _add('OPTIONS', path, handler, middleware);

  /// 注册中间件，[path] 为 '*' 时作用于所有请求，否则作用于该路径及其全部子路径
  ///
  /// ```dart
  /// app.use((c, next) {
  ///   print('${c.method} ${c.path}');
  ///   return next();
  /// });
  /// app.use(myAuth, path: '/api');
  /// ```
  ElServer use(ElMiddleware middleware, {String path = '*'}) => _add('ALL', path, middleware);

  /// 自定义 404 处理
  ElServer notFound(ElHandler handler) {
    _notFoundHandler = handler;
    return this;
  }

  /// 自定义错误处理
  ElServer onError(ElErrorHandler handler) {
    _errorHandler = handler;
    return this;
  }

  /// 同步注册带公共前缀的路由。支持嵌套，错误和 404 由主应用处理。
  ElServer group(String prefix, void Function(ElServer group) configure) {
    final group = ElServer();
    configure(group);
    return route(prefix, group);
  }

  /// 复制子应用当前的路由和中间件到 [basePath] 下，不复制 onError、notFound。
  ///
  /// ```dart
  /// final api = ElServer()..get('/users', (c) => c.json({'users': []}));
  /// final app = ElServer()..route('/api/v1', api); // GET /api/v1/users
  /// ```
  ElServer route(String basePath, ElServer subApp) {
    final prefix = basePath.endsWith('/') ? basePath.substring(0, basePath.length - 1) : basePath;
    for (final entry in subApp._router.routes) {
      final path = entry.path.startsWith('/') ? prefix + entry.path : '$prefix/${entry.path}';
      _add(entry.method, path, entry.handler, entry.middleware);
    }
    return this;
  }

  /// 处理请求（无 HTTP 层，测试入口）
  ///
  /// ```dart
  /// final res = await app.handle(ElRequest('GET', Uri.parse('http://localhost/users/1')));
  /// ```
  Future<ElResponse> handle(ElRequest request) async {
    final match = _router.match(request.method, request.path);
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
  Map<String, String> _paramsOf(ElMatchResult match) {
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

  ElServer _add(String method, String path, Object handler, [List<ElMiddleware> middleware = const []]) {
    _router.add(method, path, handler, middleware: middleware);
    return this;
  }

  /// 直接执行匹配结果，不再为每次请求构造一组 handler 包装函数。
  Future<ElResponse> _compose(List<ElRouteEntry> entries, ElContext context) {
    var index = -1;

    Future<ElResponse> dispatch(int i) async {
      if (i <= index) throw StateError('ElServer Error: next() 被多次调用');
      index = i;

      ElResponse response;
      try {
        if (i == entries.length) {
          // 在中间件之后判断，允许 CORS 预检等先行返回。
          final allowed = _router.allowedMethods(context.path);
          if (allowed.isNotEmpty) {
            response = context.text('Method Not Allowed', statusCode: 405, headers: {'allow': allowed.join(', ')});
          } else {
            response = _notFoundHandler == null ? context.notFound() : await _notFoundHandler!(context);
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
        response = await _handleError(error, stack, context);
      }
      return context.recordResponse(response);
    }

    return dispatch(0);
  }

  /// 错误处理器自身失败时直接兜底，避免外层中间件重复调用它。
  Future<ElResponse> _handleError(Object error, StackTrace stack, ElContext context) async {
    context.error = error;
    context.stackTrace = stack;
    final handler = _errorHandler;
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
      response.headers.forEach((key, value) {
        if (key.toLowerCase() == 'set-cookie') {
          httpResponse.headers.add(key, value);
        } else {
          httpResponse.headers.set(key, value);
        }
      });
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

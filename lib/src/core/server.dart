import 'dart:async';
import 'dart:io';

import 'package:el_log/el_log.dart';

import 'context.dart';
import 'request.dart';
import 'response.dart';
import 'router.dart';

/// 路由处理器：接收 [ElContext]，返回 [ElResponse]
typedef ElHandler = FutureOr<ElResponse> Function(ElContext c);

/// 中间件：在调用 [next] 前后执行逻辑，可直接返回响应提前终止
/// （如 `c.json(...)`），也可直接 return 响应对象。
typedef ElMiddleware = FutureOr<void> Function(ElContext c, ElNext next);

/// 调用下一个中间件
typedef ElNext = Future<void> Function();

/// 错误处理器
typedef ElErrorHandler = FutureOr<ElResponse> Function(Object error, ElContext c);

/// 中间件链条目（统一为 (c, next) 签名）
typedef _ElChain = FutureOr<void> Function(ElContext c, ElNext next);

/// 简洁的 Hono 风格 Web 框架。
///
/// ```dart
/// final app = ElServer();
/// app.use((c, next) async {
///   await next();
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

  /// 注册 GET 路由
  ///
  /// 路径支持参数 `:id` 与通配 `*` / `*filepath`：
  /// ```dart
  /// app.get('/users/:id', (c) => c.json({'id': c.param('id')}));
  /// app.get('/files/*', (c) => c.text('file'));
  /// ```
  ElServer get(String path, ElHandler handler) => _add('GET', path, handler);

  /// 注册 POST 路由
  ElServer post(String path, ElHandler handler) => _add('POST', path, handler);

  /// 注册 PUT 路由
  ElServer put(String path, ElHandler handler) => _add('PUT', path, handler);

  /// 注册 DELETE 路由
  ElServer delete(String path, ElHandler handler) => _add('DELETE', path, handler);

  /// 注册 PATCH 路由
  ElServer patch(String path, ElHandler handler) => _add('PATCH', path, handler);

  /// 注册 HEAD 路由（未注册时 HEAD 请求自动降级为 GET）
  ElServer head(String path, ElHandler handler) => _add('HEAD', path, handler);

  /// 注册 OPTIONS 路由
  ElServer options(String path, ElHandler handler) => _add('OPTIONS', path, handler);

  /// 注册中间件，[path] 为 '*' 时作用于所有请求，否则作用于该路径及其全部子路径
  ///
  /// ```dart
  /// app.use((c, next) async {
  ///   print('${c.method} ${c.path}');
  ///   await next();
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

  /// 挂载子应用到 [basePath] 前缀下，子应用的中间件（ALL 条目）一并生效
  ///
  /// ```dart
  /// final api = ElServer()..get('/users', (c) => c.json({'users': []}));
  /// final app = ElServer()..route('/api/v1', api); // GET /api/v1/users
  /// ```
  ElServer route(String basePath, ElServer subApp) {
    final prefix = basePath.endsWith('/') ? basePath.substring(0, basePath.length - 1) : basePath;
    for (final entry in subApp._router.routes) {
      final path = entry.path.startsWith('/') ? prefix + entry.path : '$prefix/${entry.path}';
      _add(entry.method, path, entry.handler);
    }
    return this;
  }

  /// 处理请求（无 HTTP 层，测试入口）
  ///
  /// ```dart
  /// final res = await app.handle(ElRequest('GET', Uri.parse('http://localhost/users/1')));
  /// ```
  Future<ElResponse> handle(ElRequest request) async {
    final method = request.method == 'HEAD' ? 'GET' : request.method;
    final match = _router.match(method, request.path);
    final params = match == null ? const <String, String>{} : _paramsOf(match);
    final context = ElContext(request, pathParams: params);
    final chain = _buildChain(match);

    try {
      return await _compose(chain, context);
    } catch (error, stack) {
      el.w(error, title: 'ElServer Error', stackTrace: stack);
      return context.text('Internal Server Error', statusCode: 500);
    }
  }

  /// 按首个条目的参数名表将位置序捕获值映射为路径参数（同路径条目参数一致）
  Map<String, String> _paramsOf(ElMatchResult match) {
    final entries = match.entries;
    for (final entry in entries) {
      if (entry.method == 'ALL' || entry.paramNames.isEmpty) continue;
      final params = <String, String>{};
      for (var i = 0; i < entry.paramNames.length; i++) {
        params[entry.paramNames[i]] = match.captured[i];
      }
      return params;
    }
    return const {};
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

  ElServer _add(String method, String path, Object handler) {
    _router.add(method, path, handler);
    return this;
  }

  /// 将匹配条目包装为统一签名 (c, next)：中间件原样使用，路由 handler
  /// 的结果经 [ElContext.finalize] 固化。
  List<_ElChain> _buildChain(ElMatchResult? match) {
    if (match == null) return const [];

    final chain = <_ElChain>[];
    for (final entry in match.entries) {
      if (entry.method == 'ALL') {
        final middleware = entry.handler as ElMiddleware;
        chain.add((c, next) => middleware(c, next));
      } else {
        final handler = entry.handler as ElHandler;
        chain.add((c, next) async {
          c.finalize(await handler(c));
        });
      }
    }
    return chain;
  }

  /// koa-compose 风格的洋葱链：错误在链内捕获（外层中间件 after 阶段仍可执行），
  /// 未命中路由时由 notFound 兜底。
  Future<ElResponse> _compose(List<_ElChain> chain, ElContext context) async {
    final notFound = _notFoundHandler ?? (c) => c.text('Not Found', statusCode: 404);
    final errorHandler = _errorHandler ?? _defaultError;

    var index = -1;

    Future<ElResponse> dispatch(int i) async {
      if (i <= index) {
        throw StateError('ElServer Error: next() 被多次调用');
      }
      index = i;

      if (context.finalized) return context.response!;

      try {
        if (i < chain.length) {
          await chain[i](context, () => dispatch(i + 1));
          if (!context.finalized) {
            throw StateError('ElServer Error: 中间件链执行完毕但未产生响应');
          }
          return context.response!;
        }
        final res = await notFound(context);
        context.finalize(res);
        return res;
      } catch (error) {
        context.error = error;
        final res = await errorHandler(error, context);
        context.finalize(res);
        return res;
      }
    }

    return dispatch(0);
  }

  static FutureOr<ElResponse> _defaultError(Object error, ElContext c) {
    el.w(error, title: 'ElServer Error');
    return c.text('Internal Server Error', statusCode: 500);
  }

  Future<void> _onRequest(HttpRequest httpRequest) async {
    final request = ElRequest.fromHttp(httpRequest);
    final response = await handle(request);
    final httpResponse = httpRequest.response;
    try {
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
      if (httpRequest.method == 'HEAD') {
        await httpResponse.close();
        return;
      }
      await for (final chunk in response.read()) {
        httpResponse.add(chunk);
      }
      await httpResponse.close();
    } catch (error) {
      el.w(error, title: 'ElServer 响应发送失败');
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

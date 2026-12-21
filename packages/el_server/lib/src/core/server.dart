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
part 'lifecycle.dart';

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
  /// 创建服务。默认不信任转发头；请求处理和空闲连接的时限可以分别关闭。
  ElServer({
    this.trustProxy,
    this.requestTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 15),
    this.maxBodySize = 1 << 20,
    this.maxMultipartSize = 10 << 20,
  }) {
    if (requestTimeout != null && requestTimeout! <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout', '必须为正数或 null');
    }
    if (idleTimeout != null && idleTimeout! <= Duration.zero) {
      throw ArgumentError.value(idleTimeout, 'idleTimeout', '必须为正数或 null');
    }
    RangeError.checkNotNegative(maxBodySize, 'maxBodySize');
    RangeError.checkNotNegative(maxMultipartSize, 'maxMultipartSize');
  }

  /// 为 null 时忽略全部 X-Forwarded-* 头。
  final ElTrustProxy? trustProxy;

  /// 生成响应的时限，不包含向客户端传输响应体的时间。null 关闭。
  final Duration? requestTimeout;

  /// 两次请求之间的空闲连接超时，由 dart:io 管理。null 关闭。
  final Duration? idleTimeout;

  /// 普通请求体上限（字节）。
  final int maxBodySize;

  /// multipart/form-data 总上限（字节），包含边界和各部分的头。
  final int maxMultipartSize;

  final _lifecycle = _Lifecycle();
  final _listeners = <ElHttpServer>{};
  final _opening = <Completer<void>>{};

  /// 已启动应用的共享资源。在启动钩子内请使用传入的资源容器。
  ElResources get resources => _lifecycle.resources ?? (throw StateError('应用尚未启动'));

  /// 按注册顺序初始化应用资源。启动失败时逆序回收已登记的资源。
  void onStart(FutureOr<void> Function(ElResources resources) setup) => _lifecycle.register(setup);

  /// 注册关闭钩子，与同一轮启动中登记的清理任务一起按相反顺序执行。
  void onClose(FutureOr<void> Function() close) => onStart((resources) => resources.onClose(close));

  /// 可显式预热；serve、request 和 handle 也会自动启动，同一轮只执行一次。
  Future<void> start() => _lifecycle.start();

  /// 关闭本应用所有监听器。无端口测试也应在结束时调用此方法释放资源。
  Future<void> close({bool force = false}) async {
    if (_opening.isNotEmpty) await Future.wait(_opening.map((pending) => pending.future));
    if (_listeners.isEmpty) return _lifecycle.close(force: force);
    await Future.wait(_listeners.toList().map((listener) => listener.close(force: force)));
  }

  Future<void> _release(ElHttpServer listener) async {
    _listeners.remove(listener);
    if (_listeners.isEmpty) await _lifecycle.close(force: listener._force);
  }

  /// 处理请求（无 HTTP 层，测试入口）
  ///
  /// ```dart
  /// final res = await app.handle(ElRequest('GET', Uri.parse('http://localhost/users/1')));
  /// ```
  Future<ElResponse> handle(ElRequest request) async {
    final match = _matcher.match(request.method, request.path);
    final params = match == null ? const <String, String>{} : _paramsOf(match);
    final startup = _lifecycle.enter();
    if (startup != null) await startup;
    final context = ElContext(request, pathParams: params, resources: resources);

    try {
      request.resolveProxy(trustProxy);
      final pending = _compose(match?.entries ?? const [], context);
      final limit = match?.entries.last.options?.requestTimeout ?? requestTimeout;
      return await (limit == null ? pending : pending.timeout(limit, onTimeout: context.expire));
    } catch (error, stack) {
      el.w(error, title: 'ElServer Error', stackTrace: stack);
      return context.text('Internal Server Error', statusCode: 500);
    } finally {
      _lifecycle.leave(context.resources);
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
  Future<ElResponse> request(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
    InternetAddress? remoteAddress,
  }) {
    final uri = url.startsWith('http') ? Uri.parse(url) : Uri.parse('http://localhost$url');
    return handle(ElRequest(method, uri, bodyContent: body, headers: headers, remoteAddress: remoteAddress));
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
    final pending = Completer<void>();
    _opening.add(pending);
    HttpServer? server;
    try {
      server = await (securityContext == null
          ? HttpServer.bind(bindHost, port, backlog: backlog ?? 0, shared: shared)
          : HttpServer.bindSecure(bindHost, port, securityContext, backlog: backlog ?? 0, shared: shared));
      await start();
      server.idleTimeout = idleTimeout;
      final listener = ElHttpServer._(
        server,
        (request, running) => _onRequest(request, securityContext != null, running),
        _release,
      );
      _listeners.add(listener);
      return listener;
    } catch (_) {
      await server?.close(force: true);
      rethrow;
    } finally {
      _opening.remove(pending);
      pending.complete();
    }
  }

  /// 直接执行匹配结果，不再为每次请求构造一组 handler 包装函数。
  Future<ElResponse> _compose(List<ElRouteEntry> entries, ElContext context) {
    var index = -1;

    Future<ElResponse> dispatch(int i) async {
      if (context.timedOut) return context.response!;
      if (context.isCancelled) return ElResponse.body(null, statusCode: 499);
      if (i <= index) throw StateError('ElServer Error: next() 被多次调用');
      index = i;

      ElResponse response;
      var owners = i < entries.length ? entries[i]._owners : [this];
      try {
        if (i == 0) {
          final req = context.req;
          final limit =
              (entries.isEmpty ? null : entries.last.options?.maxBodySize) ??
              (req.mediaType == 'multipart/form-data' ? maxMultipartSize : maxBodySize);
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
        if (context.timedOut) return context.response!;
        if (context.isCancelled) return ElResponse.body(null, statusCode: 499);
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

  Future<void> _onRequest(HttpRequest httpRequest, bool secure, ElHttpServer running) async {
    final httpResponse = httpRequest.response;
    ElRequest? active;
    try {
      final request = ElRequest.fromHttp(httpRequest, secure: secure);
      active = request;
      // 未主动 close 或移交 WebSocket 时，传输层提前结束视为客户端断开。
      unawaited(
        httpResponse.done.then<void>(
          (_) => active?.cancel(ElCancelReason.disconnected),
          onError: (Object _) => request.cancel(ElCancelReason.disconnected),
        ),
      );
      final response = await handle(request);
      if (request.cancelReason == ElCancelReason.disconnected) return;
      for (final key in response.headers.keys) {
        httpResponse.headers.set(key, response.headers.getAll(key));
      }
      if (response is ElWebSocketUpgrade) {
        active = null;
        final socket = await WebSocketTransformer.upgrade(httpRequest);
        running._attach(socket, response);
        return;
      }
      httpResponse.statusCode = response.statusCode;
      // SSE 等流式场景关闭缓冲，保证实时推送
      if ((response.headers['content-type'] ?? '').contains('text/event-stream')) {
        httpResponse.bufferOutput = false;
      }
      // 不向无正文响应写入空流，否则 chunked 结束符会残留在复用的连接上。
      final noBody = response.statusCode == 204 || response.statusCode == 304;
      if (noBody) {
        httpResponse.headers.chunkedTransferEncoding = false;
      } else if (httpRequest.method != 'HEAD') {
        if (response.body.contentLength == null) {
          // dart:io 断连时可能只取消上游订阅，addStream 本身仍正常完成。
          var ended = false;
          final stream = response.read().transform(
            StreamTransformer<List<int>, List<int>>.fromHandlers(
              handleDone: (sink) {
                ended = true;
                sink.close();
              },
            ),
          );
          await httpResponse.addStream(stream);
          if (!ended) request.cancel(ElCancelReason.disconnected);
        } else {
          await httpResponse.addStream(response.read());
        }
      }
      active = null;
      await httpResponse.close();
    } catch (error, stack) {
      if (error is SocketException || error is HttpException) active?.cancel(ElCancelReason.disconnected);
      active = null;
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
  ElHttpServer._(this._server, Future<void> Function(HttpRequest, ElHttpServer) handle, this._release) {
    _server.listen(
      (request) async {
        _active++;
        try {
          await handle(request, this);
        } finally {
          _active--;
          if (_active == 0) _finishDrain();
        }
      },
      onError: (Object error, StackTrace stack) {
        el.w(error, title: 'ElServer 连接错误', stackTrace: stack);
      },
    );
  }

  int _active = 0;
  Completer<void>? _drain;
  final _sockets = <WebSocket>{};
  bool _closing = false;
  bool _force = false;

  // 升级后连接已脱离 HttpServer，不再计入 HTTP 请求，也不能依赖 HttpServer.close 回收。
  void _attach(WebSocket socket, ElWebSocketUpgrade upgrade) {
    if (_closing) {
      unawaited(socket.close(WebSocketStatus.goingAway));
      return;
    }
    _sockets.add(socket);
    unawaited(_watch(socket, upgrade));
  }

  Future<void> _watch(WebSocket socket, ElWebSocketUpgrade upgrade) async {
    try {
      await Future.wait<void>([
        socket.done.then<void>((_) {}),
        Future<void>.sync(() => upgrade.onOpen(socket)),
      ], eagerError: true);
    } catch (error, stack) {
      el.w(error, title: 'ElServer WebSocket', stackTrace: stack);
      await socket.close(WebSocketStatus.internalServerError);
    } finally {
      _sockets.remove(socket);
    }
  }

  /// 包含尚未写完的流式响应。
  int get activeRequests => _active;

  void _finishDrain() {
    final drain = _drain;
    if (drain != null && !drain.isCompleted) drain.complete();
  }

  final HttpServer _server;
  final Future<void> Function(ElHttpServer) _release;
  Future<void>? _closed;

  /// 绑定的主机地址
  String get host => _server.address.host;

  /// 监听端口
  int get port => _server.port;

  /// 停止接收请求，通知 WebSocket 客户端离开，再等待在途响应写完。
  Future<void> close({bool force = false}) {
    _force |= force;
    if (_force && _closing && _active > 0) {
      unawaited(_server.close(force: true));
      _finishDrain();
    }
    return _closed ??= _shutdown(force);
  }

  Future<void> _shutdown(bool force) async {
    _closing = true;
    for (final socket in _sockets.toList()) {
      unawaited(socket.close(WebSocketStatus.goingAway));
    }
    await _server.close(force: force);
    if (!_force && _active > 0) await (_drain ??= Completer<void>()).future;
    await _release(this);
  }
}

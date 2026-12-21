import 'dart:async';
import 'dart:io';

import 'handler.dart';
import 'headers.dart';
import 'http_exception.dart';
import 'request.dart';
import 'response.dart';

part 'context_storage.dart';
part 'resources.dart';

/// 请求上下文：请求访问、参数读取、上下文变量、响应生成三合一。
///
/// 设计参照 Hono 的 Context：
/// - 请求侧：`c.req` / `c.param` / `c.queryParam` / `c.method` / `c.path`
/// - 通信侧：`c.write` / `c.read`（中间件间传递数据）、`c.header`（追加响应头）
/// - 响应侧：`c.json` / `c.text` / `c.html` / `c.stream` / `c.redirect` / `c.notFound`
class ElContext {
  ElContext(this.request, {Map<String, String>? pathParams, ElResources? resources})
    : resources = resources ?? (ElResources()..seal()),
      _pathParams = pathParams ?? const {};

  /// 当前应用的共享资源，与每次请求独立的 [read]、[write] 分开。
  final ElResources resources;

  static final _zoneKey = Object();

  /// 仅在 [contextStorage] 下游及其异步调用链中可用，请求超时或结束后返回 null。
  static ElContext? get maybeCurrent {
    final context = (Zone.current[_zoneKey] as _RequestSlot?)?.context;
    return context != null && !context.timedOut ? context : null;
  }

  /// 获取当前请求，不在有效请求内时抛出 [StateError]。
  static ElContext get current => maybeCurrent ?? (throw StateError('当前没有可用请求，请确认已启用 contextStorage()'));

  /// 请求对象
  final ElRequest request;

  /// 快捷访问请求对象（Hono 风格）
  ElRequest get req => request;

  /// 请求方法
  String get method => request.method;

  /// 请求路径（不含 query）
  String get path => request.path;

  /// 请求头
  ElHeaders get headers => request.headers;

  /// 查询参数
  Map<String, String> get query => request.queryParameters;

  /// 当前路由的全部路径参数，只读，适合批量校验。
  Map<String, String> get pathParams => Map.unmodifiable(_pathParams);

  /// 请求处理过程中产生的错误（供 after 阶段中间件检查）
  Object? error;

  /// 最近一次请求处理异常的原始堆栈，可在 onError 中读取。
  StackTrace? stackTrace;

  /// 已返回超时响应。异步任务可在副作用之前检查此标记，主动停止后续工作。
  bool get timedOut => _timedOut;
  bool _timedOut = false;

  /// 在异步任务产生副作用前检查是否超时或已断连。
  bool get isCancelled => request.cancelReason != null;

  /// 取消通知。可配合 Future.any 或 then 释放本次请求的订阅、定时器等。
  Future<ElCancelReason> get cancelled => request.cancelled;

  /// 最近一层返回的响应，供 await next() 之后的日志等逻辑读取。
  ElResponse? get response => _response;
  ElResponse? _response;

  /// 路径参数（由路由匹配填充）
  final Map<String, String> _pathParams;

  /// 上下文变量（中间件间传递）
  late final _variables = <ElKey<Object>, Object>{};

  /// 追加的响应头（响应生成时合并）
  ElHeaders? _responseHeaders;
  ElHeaders? _defaults;

  /// 读取路径参数，不存在时抛 [ArgumentError]
  ///
  /// ```dart
  /// app.get('/users/:id', (c) => c.json({'id': c.param('id')}));
  /// ```
  String param(String name) {
    final value = _pathParams[name];
    if (value == null) {
      throw ArgumentError('ElServer Error: 路径参数 "$name" 不存在');
    }
    return value;
  }

  /// 按 URL 中的顺序读取全部同名参数，缺失时返回空列表。
  List<String> queries(String name) => request.queryParametersAll[name] ?? const [];

  /// 读取查询参数，缺失且无默认值时抛出 HTTP 400。
  String queryParam(String name, [String? defaultValue]) {
    final value = query[name];
    if (value == null && defaultValue == null) {
      throw ElHttpException(400, 'Missing query parameter: $name');
    }
    return value ?? defaultValue!;
  }

  /// 写入仅当前请求可见的值。相同键再次写入时替换旧值。
  void write<T extends Object>(ElKey<T> key, T value) => key._put(_variables, value);

  /// 读取上下文变量，不存在时返回 null
  T? read<T extends Object>(ElKey<T> key) => _variables[key] as T?;

  /// 为本次请求添加响应头，即使中间件替换响应也会保留。
  void header(String key, String value) {
    if (_timedOut) return;
    final pending = _responseHeaders ??= ElHeaders();
    if (key.toLowerCase() == 'set-cookie') {
      pending.add(key, value);
      _response?.headers.add(key, value);
    } else {
      pending[key] = value;
      _response?.headers[key] = value;
    }
  }

  /// 写入独立的 Set-Cookie 头；过期时间、路径等使用 dart:io 的 Cookie 配置。
  void cookie(Cookie cookie) => header('set-cookie', cookie.toString());

  /// JSON 响应
  ElResponse json(Object? body, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse.json(body, statusCode: statusCode, headers: headers);
  }

  /// 纯文本响应
  ElResponse text(String text, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse.text(text, statusCode: statusCode, headers: headers);
  }

  /// HTML 响应
  ElResponse html(String html, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse.html(html, statusCode: statusCode, headers: headers);
  }

  /// 原始字节响应
  ElResponse body(Object? body, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse.body(body, statusCode: statusCode, headers: headers);
  }

  /// 流式响应（文件下载、SSE 等）
  ElResponse stream(Stream<List<int>> body, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse.stream(body, statusCode: statusCode, headers: headers);
  }

  /// 重定向响应，默认 302
  ElResponse redirect(String location, [int statusCode = 302]) {
    return ElResponse.redirect(location, statusCode);
  }

  /// 404 响应
  ElResponse notFound([String message = 'Not Found']) {
    return ElResponse.notFound(body: message);
  }

  /// 底层 dart:io 的 [HttpRequest]（serve() 分发时可用）
  HttpRequest? get raw => request.raw;
}

/// 分发器维护只读响应视图，响应本身始终由返回值决定。
extension ElContextDispatch on ElContext {
  /// 仅补齐缺失的响应头，业务响应、异常响应与超时响应走同一条路径。
  void defaultHeaders(ElHeaders headers) {
    (_defaults ??= ElHeaders()).addAll(headers);
  }

  /// 超时后不再接受迟到的业务响应或响应头。
  ElResponse expire() {
    error = ElHttpException(503, 'Request processing timed out');
    final response = recordResponse(ElResponse.text('Service Unavailable', statusCode: 503));
    _timedOut = true;
    request.cancel(ElCancelReason.timeout);
    return response;
  }

  ElResponse recordResponse(ElResponse response) {
    if (_timedOut) return _response!;
    if (!identical(_response, response)) {
      _defaults?.forEach((name, value) => response.headers.putIfAbsent(name, () => value));
      final headers = _responseHeaders;
      headers?.forEach((key, value) {
        if (key == 'set-cookie') {
          for (final cookie in headers.getAll(key)) {
            response.headers.add(key, cookie);
          }
        } else {
          response.headers[key] = value;
        }
      });
      _response = response;
    }
    return response;
  }
}

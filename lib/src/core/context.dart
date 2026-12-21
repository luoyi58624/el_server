import 'dart:io';

import 'request.dart';
import 'response.dart';

/// 请求上下文：请求访问、参数读取、上下文变量、响应生成三合一。
///
/// 设计参照 Hono 的 Context：
/// - 请求侧：`c.req` / `c.param` / `c.queryParam` / `c.method` / `c.path`
/// - 通信侧：`c.set` / `c.get`（中间件间传递数据）、`c.header`（追加响应头）
/// - 响应侧：`c.json` / `c.text` / `c.html` / `c.stream` / `c.redirect` / `c.notFound`
class ElContext {
  ElContext(this.request, {Map<String, String>? pathParams}) : _pathParams = pathParams ?? const {};

  /// 请求对象
  final ElRequest request;

  /// 快捷访问请求对象（Hono 风格）
  ElRequest get req => request;

  /// 请求方法
  String get method => request.method;

  /// 请求路径（不含 query）
  String get path => request.path;

  /// 请求头
  Map<String, String> get headers => request.headers;

  /// 查询参数
  Map<String, String> get query => request.queryParameters;

  /// 是否已生成响应（中间件链据此提前终止）
  bool finalized = false;

  /// 请求处理过程中产生的错误（供 after 阶段中间件检查）
  Object? error;

  /// 已生成的响应
  ElResponse? get response => _response;
  ElResponse? _response;

  /// 路径参数（由路由匹配填充）
  final Map<String, String> _pathParams;

  /// 上下文变量（中间件间传递）
  final Map<String, Object> _variables = {};

  /// 追加的响应头（响应生成时合并）
  final Map<String, String> _responseHeaders = {};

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

  /// 读取查询参数，缺失且无默认值时抛 [ArgumentError]
  String queryParam(String name, [String? defaultValue]) {
    final value = query[name];
    if (value == null && defaultValue == null) {
      throw ArgumentError('ElServer Error: 查询参数 "$name" 不存在');
    }
    return value ?? defaultValue!;
  }

  /// 设置上下文变量
  void set(String key, Object value) {
    _variables[key] = value;
  }

  /// 读取上下文变量，不存在时返回 null
  T? get<T>(String key) => _variables[key] as T?;

  /// 追加响应头：响应已生成（after 阶段）时直接写入响应，否则暂存待合并
  void header(String key, String value) {
    final res = _response;
    if (res != null) {
      res.headers[key] = value;
    } else {
      _responseHeaders[key] = value;
    }
  }

  /// 固化响应：合并追加的响应头并标记 [finalized]
  void finalize(ElResponse response) {
    if (_response != null) return;
    response.headers.addAll(_responseHeaders);
    _response = response;
    finalized = true;
  }

  ElResponse _finalize(ElResponse response) {
    finalize(response);
    return response;
  }

  /// JSON 响应
  ElResponse json(Object? body, {int statusCode = 200, Map<String, String>? headers}) {
    return _finalize(ElResponse.json(body, statusCode: statusCode, headers: headers));
  }

  /// 纯文本响应
  ElResponse text(String text, {int statusCode = 200, Map<String, String>? headers}) {
    return _finalize(ElResponse.text(text, statusCode: statusCode, headers: headers));
  }

  /// HTML 响应
  ElResponse html(String html, {int statusCode = 200, Map<String, String>? headers}) {
    return _finalize(ElResponse.html(html, statusCode: statusCode, headers: headers));
  }

  /// 原始字节响应
  ElResponse body(Object? body, {int statusCode = 200, Map<String, String>? headers}) {
    return _finalize(ElResponse.body(body, statusCode: statusCode, headers: headers));
  }

  /// 流式响应（文件下载、SSE 等）
  ElResponse stream(Stream<List<int>> body, {int statusCode = 200, Map<String, String>? headers}) {
    return _finalize(ElResponse.stream(body, statusCode: statusCode, headers: headers));
  }

  /// 重定向响应，默认 302
  ElResponse redirect(String location, [int statusCode = 302]) {
    return _finalize(ElResponse.redirect(location, statusCode));
  }

  /// 404 响应
  ElResponse notFound([String message = 'Not Found']) {
    return _finalize(ElResponse.notFound(body: message));
  }

  /// 底层 dart:io 的 [HttpRequest]（serve() 分发时可用）
  HttpRequest? get raw => request.raw;
}

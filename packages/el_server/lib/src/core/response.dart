import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'body.dart';
import 'headers.dart';

/// HTTP 响应对象，由 [ElServer] 的 handler 返回或经 [ElContext] 的响应方法创建。
class ElResponse {
  ElResponse._(
    this._statusCode, {
    Object? bodyContent,
    Map<String, String>? headers,
    String? contentType,
    Encoding? encoding,
  }) : _body = ElBody(bodyContent, encoding),
       headers = ElHeaders(headers) {
    if (contentType != null) this.headers.putIfAbsent('content-type', () => contentType);
    if (statusCode < 100) {
      throw ArgumentError('ElServer Error: 无效的 HTTP 状态码 $statusCode');
    }
  }

  /// HTTP 状态码
  int get statusCode => _statusCode;
  int _statusCode;

  /// 响应头
  final ElHeaders headers;

  /// 响应体
  ElBody get body => _body;
  ElBody _body;

  /// 原始字节响应
  factory ElResponse.body(Object? body, {int statusCode = 200, Map<String, String>? headers, Encoding? encoding}) {
    return ElResponse._(statusCode, bodyContent: body, headers: headers, encoding: encoding);
  }

  /// JSON 响应，Content-Type 为 application/json
  factory ElResponse.json(Object? body, {int statusCode = 200, Map<String, String>? headers, Encoding? encoding}) {
    return ElResponse._(
      statusCode,
      bodyContent: jsonEncode(body),
      contentType: 'application/json',
      headers: headers,
      encoding: encoding,
    );
  }

  /// 纯文本响应，Content-Type 为 text/plain; charset=utf-8
  factory ElResponse.text(String text, {int statusCode = 200, Map<String, String>? headers, Encoding? encoding}) {
    return ElResponse._(
      statusCode,
      bodyContent: text,
      contentType: 'text/plain; charset=utf-8',
      headers: headers,
      encoding: encoding,
    );
  }

  /// HTML 响应，Content-Type 为 text/html; charset=utf-8
  factory ElResponse.html(String html, {int statusCode = 200, Map<String, String>? headers, Encoding? encoding}) {
    return ElResponse._(
      statusCode,
      bodyContent: html,
      contentType: 'text/html; charset=utf-8',
      headers: headers,
      encoding: encoding,
    );
  }

  /// 流式响应（文件下载、SSE 等）
  factory ElResponse.stream(Stream<List<int>> body, {int statusCode = 200, Map<String, String>? headers}) {
    return ElResponse._(statusCode, bodyContent: body, headers: headers);
  }

  /// 404 响应
  factory ElResponse.notFound({Object? body}) {
    return ElResponse._(404, bodyContent: body ?? 'Not Found');
  }

  /// 500 响应
  factory ElResponse.internalServerError({Object? body}) {
    return ElResponse._(500, bodyContent: body ?? 'Internal Server Error');
  }

  /// 重定向响应，[statusCode] 必须是 3xx，默认 302
  factory ElResponse.redirect(String location, [int statusCode = 302]) {
    if (statusCode < 300 || statusCode >= 400) {
      throw ArgumentError('ElServer Error: 重定向状态码必须是 3xx，当前为 $statusCode');
    }
    return ElResponse._(statusCode, bodyContent: '', headers: {'location': location});
  }

  /// 读取响应体字节流（一次性）
  Stream<List<int>> read() => body.read();

  /// 读取响应体为字符串（一次性）
  Future<String> readAsString([Encoding? encoding]) async {
    return (encoding ?? utf8).decodeStream(read());
  }
}

/// 仅供传输中间件使用。保留原响应及多值头，避免重新合并上下文中的 Cookie。
extension ElResponseEncoding on ElResponse {
  /// 仅对已知长度的内存正文使用。恢复一次性读取语义，不复制正文。
  Future<List<int>> bufferedBytes() async {
    if (body.contentLength == 0) return const [];
    final bytes = await read().single;
    _body = ElBody(bytes, body.encoding);
    return bytes;
  }

  /// 保留缓存和多值头，不触发上下文再次合并 Cookie。
  void notModified() {
    _statusCode = 304;
    _body = ElBody(null);
    headers.remove('content-length');
    headers.remove('transfer-encoding');
    headers.remove('content-encoding');
  }

  void encodeBody(StreamTransformer<List<int>, List<int>> encoder) {
    _body = ElBody(read().transform(encoder));
  }
}

/// 仅标记升级意图，外层中间件仍可换掉响应；最终由 HTTP 适配层接管连接。
final class ElWebSocketUpgrade extends ElResponse {
  ElWebSocketUpgrade(this.onOpen) : super._(101);

  final FutureOr<void> Function(WebSocket socket) onOpen;
}

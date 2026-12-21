import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:el_annotation/el_annotation.dart';

import 'body.dart';
import 'headers.dart';
import 'http_exception.dart';

part 'proxy.dart';

/// 取消仅通知业务停止工作，不能强制中断已执行的 Future。
enum ElCancelReason { timeout, disconnected }

/// HTTP 请求对象。
///
/// 可以手动构造（配合 [ElServer.handle] 直接走完整请求处理链路，用于测试），
/// 也可以由 [ElServer.serve] 从 dart:io 的 [HttpRequest] 转换而来。
class ElRequest {
  /// 创建请求对象，[bodyContent] 可以是 [String]、`List<int>`、`Stream<List<int>>` 或 null
  ElRequest(
    this.method,
    this.uri, {
    Object? bodyContent,
    Map<String, String>? headers,
    this.raw,
    InternetAddress? remoteAddress,
  }) : remoteAddress = raw?.connectionInfo?.remoteAddress ?? remoteAddress,
       body = ElBody(bodyContent),
       headers = ElHeaders(headers) {
    if (method.isEmpty) {
      throw ArgumentError.value(method, 'method', 'ElServer Error: 请求方法不能为空');
    }
  }

  /// 请求方法（GET / POST 等）
  final String method;

  /// 直连请求的 URI，不受转发头影响。
  final Uri uri;

  /// TCP 对端地址。手工构建的请求未指定地址时为 null。
  final InternetAddress? remoteAddress;

  InternetAddress? _client;
  String? _protocol;
  String? _hostname;

  /// 仅跳过可信代理，返回最近的不可信地址。
  String? get ip => (_client ?? remoteAddress)?.address;

  /// 外部请求协议；直连时由监听器的 TLS 配置决定。
  String get protocol => _protocol ?? uri.scheme;

  /// 外部请求主机名，不含端口。
  String get hostname => _hostname ?? uri.host;

  /// 外部请求是否使用 HTTPS。
  bool get secure => protocol == 'https';

  /// 请求头，支持大小写不敏感的查找与多值读取。
  final ElHeaders headers;

  /// 按请求顺序解析 Cookie，不对值进行 URL 解码。
  List<Cookie> get cookies {
    final result = <Cookie>[];
    for (final line in headers.getAll('cookie')) {
      for (final pair in line.split(';')) {
        final split = pair.indexOf('=');
        if (split < 1) continue;
        final name = pair.substring(0, split).trim();
        var value = pair.substring(split + 1).trim();
        if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
          value = value.substring(1, value.length - 1);
        }
        try {
          result.add(Cookie(name, value));
        } on FormatException {
          // 忽略无效的单项，其余 Cookie 仍可读取。
        }
      }
    }
    return result;
  }

  /// 规范化的媒体类型，不包含 charset、boundary 等参数。
  String? get mediaType => headers['content-type']?.split(';').first.trim().toLowerCase();

  /// 请求体
  final ElBody body;

  /// 底层 dart:io 的 [HttpRequest]，由 serve() 分发时携带，可用于 WebSocket 升级等
  final HttpRequest? raw;

  Completer<ElCancelReason>? _cancelled;
  ElCancelReason? _cancelReason;

  /// 请求被取消的原因，正常请求为 null。
  ElCancelReason? get cancelReason => _cancelReason;

  /// 首次取消时完成。仅在业务需要等待取消时创建 Future。
  Future<ElCancelReason> get cancelled {
    final reason = _cancelReason;
    if (reason != null) return Future.value(reason);
    return (_cancelled ??= Completer<ElCancelReason>()).future;
  }

  /// 请求路径（不含 query）
  String get path => uri.path;

  /// 查询参数
  Map<String, String> get queryParameters => uri.queryParameters;

  /// 保留每个查询参数的全部值，包括重复值和空字符串。
  Map<String, List<String>> get queryParametersAll => uri.queryParametersAll;

  /// 读取请求体为字符串（一次性）
  Future<String> text() async {
    try {
      return await utf8.decodeStream(body.read());
    } on FormatException {
      throw ElHttpException(400, 'Invalid UTF-8');
    }
  }

  /// 读取请求体为字节（一次性，multipart 等二进制场景）
  Future<Uint8List> bytes() async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in body.read()) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Object?> _decodeJson() async {
    final type = mediaType;
    if (type != null && type != 'application/json' && !type.endsWith('+json')) {
      throw ElHttpException(415, 'Expected JSON');
    }
    final source = await text();
    try {
      return jsonDecode(source);
    } on FormatException {
      throw ElHttpException(400, 'Invalid JSON');
    }
  }

  /// 解析 JSON 对象。格式错误或顶层类型不符返回 400，显式声明非 JSON 类型返回 415。
  ///
  /// 字段静态类型为 `Object?`，可用 `data['id'].toIntOrNull()` 等扩展按需转换。
  /// 不自动转换字段或检查必填项。需要数组或标量时使用 [jsonOf]。
  Future<Map<String, Object?>> json() async {
    final data = await _decodeJson();
    if (data is! Map<String, Object?>) throw ElHttpException(400, 'Expected JSON object');
    return data;
  }

  /// 解析请求体为 JSON 并转换为 T（一次性）。
  ///
  /// 三种用法：
  /// - [fromJson]：自定义转换器，最通用：
  ///   ```dart
  ///   final user = await c.req.jsonOf<User>(fromJson: (json) => User.fromJson(json));
  ///   ```
  /// - [serialize]：ElSerialize 转换器。转换器返回 null 且 T 非空时返回 400：
  ///   ```dart
  ///   final time = await c.req.jsonOf<DateTime>(serialize: const ElDateTimeSerialize());
  ///   ```
  /// - 都不传：直接转换为 Map / List / 基础类型：
  ///   ```dart
  ///   final data = await c.req.jsonOf<List<Object?>>();
  ///   ```
  Future<T> jsonOf<T>({T Function(dynamic json)? fromJson, ElSerialize<T>? serialize}) async {
    final data = await _decodeJson();
    if (fromJson != null) return fromJson(data);
    final value = serialize == null ? data : serialize.deserialize(data is String ? data : jsonEncode(data));
    if (value is! T) throw ElHttpException(400, 'Unexpected JSON type');
    return value;
  }

  /// 从 dart:io 的 [HttpRequest] 转换。由监听器明确告知是否启用 TLS，不根据端口推断。
  factory ElRequest.fromHttp(HttpRequest httpRequest, {bool secure = false}) {
    final scheme = secure ? 'https' : 'http';
    final host = httpRequest.headers.value('host') ?? 'localhost';
    final headers = ElHeaders();
    httpRequest.headers.forEach((key, values) {
      for (final value in values) {
        headers.add(key, value);
      }
    });
    late final ElRequest request;
    request = ElRequest(
      httpRequest.method,
      Uri.parse('$scheme://$host')
          .replace(path: httpRequest.uri.path, query: httpRequest.uri.hasQuery ? httpRequest.uri.query : null),
      bodyContent: httpRequest.handleError((Object error, StackTrace stack) {
        if (error is HttpException || error is SocketException) request.cancel(ElCancelReason.disconnected);
        Error.throwWithStackTrace(error, stack);
      }),
      headers: headers,
      raw: httpRequest,
    );
    return request;
  }
}

/// 仅供分发器标记请求取消，重复通知保留第一次的原因。
extension ElRequestCancellation on ElRequest {
  void cancel(ElCancelReason reason) {
    if (_cancelReason != null) return;
    _cancelReason = reason;
    _cancelled?.complete(reason);
  }
}

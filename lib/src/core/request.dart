import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:el_annotation/el_annotation.dart';

import 'body.dart';
import 'headers.dart';
import 'http_exception.dart';

/// HTTP 请求对象。
///
/// 可以手动构造（配合 [ElServer.handle] 直接走完整请求处理链路，用于测试），
/// 也可以由 [ElServer.serve] 从 dart:io 的 [HttpRequest] 转换而来。
class ElRequest {
  /// 创建请求对象，[bodyContent] 可以是 [String]、`List<int>`、`Stream<List<int>>` 或 null
  ElRequest(this.method, this.uri, {Object? bodyContent, Map<String, String>? headers, this.raw})
    : body = ElBody(bodyContent),
      headers = ElHeaders(headers) {
    if (method.isEmpty) {
      throw ArgumentError.value(method, 'method', 'ElServer Error: 请求方法不能为空');
    }
  }

  /// 请求方法（GET / POST 等）
  final String method;

  /// 请求的完整 URI
  final Uri uri;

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

  /// 请求路径（不含 query）
  String get path => uri.path;

  /// 查询参数
  Map<String, String> get queryParameters => uri.queryParameters;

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
  Future<Map<String, dynamic>> json() async {
    final data = await _decodeJson();
    if (data is! Map<String, dynamic>) throw ElHttpException(400, 'Expected JSON object');
    return data;
  }

  /// 解析请求体为 JSON 并转换为 T（一次性）。
  ///
  /// 三种用法：
  /// - [fromJson]：自定义转换器，最通用：
  ///   ```dart
  ///   final user = await c.req.jsonOf<User>(fromJson: (json) => User.fromJson(json));
  ///   ```
  /// - [serialize]：ElSerialize 转换器（如 ElDateTimeSerialize）：
  ///   ```dart
  ///   final time = await c.req.jsonOf<DateTime>(serialize: const ElDateTimeSerialize());
  ///   ```
  /// - 都不传：直接转换为 Map / List / 基础类型：
  ///   ```dart
  ///   final data = await c.req.jsonOf<Map<String, dynamic>>();
  ///   ```
  Future<T> jsonOf<T>({T Function(dynamic json)? fromJson, ElSerialize<T>? serialize}) async {
    final data = await _decodeJson();
    if (fromJson != null) return fromJson(data);
    if (serialize != null) {
      return serialize.deserialize(data is String ? data : jsonEncode(data)) as T;
    }
    if (data is! T) throw ElHttpException(400, 'Unexpected JSON type');
    return data;
  }

  /// 从 dart:io 的 [HttpRequest] 转换
  factory ElRequest.fromHttp(HttpRequest httpRequest) {
    final scheme = httpRequest.connectionInfo?.localPort == 443 ? 'https' : 'http';
    final host = httpRequest.headers.value('host') ?? 'localhost';
    final headers = ElHeaders();
    httpRequest.headers.forEach((key, values) {
      for (final value in values) {
        headers.add(key, value);
      }
    });
    return ElRequest(
      httpRequest.method,
      Uri.parse('$scheme://$host${httpRequest.uri}'),
      bodyContent: httpRequest,
      headers: headers,
      raw: httpRequest,
    );
  }
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:el_annotation/el_annotation.dart';

import 'body.dart';

/// HTTP 请求对象。
///
/// 可以手动构造（配合 [ElServer.handle] 直接走完整请求处理链路，用于测试），
/// 也可以由 [ElServer.serve] 从 dart:io 的 [HttpRequest] 转换而来。
class ElRequest {
  /// 创建请求对象，[bodyContent] 可以是 [String]、`List<int>`、`Stream<List<int>>` 或 null
  ElRequest(this.method, this.uri, {Object? bodyContent, Map<String, String>? headers, this.raw})
    : body = ElBody(bodyContent),
      headers = headers ?? {} {
    if (method.isEmpty) {
      throw ArgumentError.value(method, 'method', 'ElServer Error: 请求方法不能为空');
    }
  }

  /// 请求方法（GET / POST 等）
  final String method;

  /// 请求的完整 URI
  final Uri uri;

  /// 请求头（首版为单值 Map，多值头按逗号合并）
  final Map<String, String> headers;

  /// 请求体
  final ElBody body;

  /// 底层 dart:io 的 [HttpRequest]，由 serve() 分发时携带，可用于 WebSocket 升级等
  final HttpRequest? raw;

  /// 请求路径（不含 query）
  String get path => uri.path;

  /// 查询参数
  Map<String, String> get queryParameters => uri.queryParameters;

  /// 读取请求体为字符串（一次性）
  Future<String> text() async => utf8.decodeStream(body.read());

  /// 读取请求体为字节（一次性，multipart 等二进制场景）
  Future<Uint8List> bytes() async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in body.read()) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// 解析请求体为 JSON Map（一次性），body 不是合法 JSON 时抛 [FormatException]
  Future<Map<String, dynamic>> json() async {
    final body = await text();
    return (jsonDecode(body) as Map).cast<String, dynamic>();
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
    final data = jsonDecode(await text());
    if (fromJson != null) return fromJson(data);
    if (serialize != null) {
      return serialize.deserialize(data is String ? data : jsonEncode(data)) as T;
    }
    return data as T;
  }

  /// 从 dart:io 的 [HttpRequest] 转换
  factory ElRequest.fromHttp(HttpRequest httpRequest) {
    final scheme = httpRequest.connectionInfo?.localPort == 443 ? 'https' : 'http';
    final host = httpRequest.headers.value('host') ?? 'localhost';
    final headers = <String, String>{};
    httpRequest.headers.forEach((key, values) {
      headers[key] = values.join(',');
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

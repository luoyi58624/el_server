import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:el_server/el_server.dart';
import 'package:path/path.dart' as p;

/// 解析后的 multipart/form-data 数据：文本字段与上传文件。
///
/// 同名多值用列表保存，[field] / [file] 取首个。
///
/// ```dart
/// app.post('/upload', (c) async {
///   final form = await c.req.multipart(
///     maxFileSize: 10 * 1024 * 1024,
///     allowedMimeTypes: ['image/*'],
///   );
///   final avatar = form.file('avatar');
///   if (avatar != null) await avatar.saveTo('uploads/${avatar.filename}');
///   final title = form.field('title');
/// });
/// ```
class ElMultipartFormData {
  /// 创建解析结果
  const ElMultipartFormData({required this.fields, required this.files});

  /// 文本字段：name → 值列表
  final Map<String, List<String>> fields;

  /// 上传文件：name → 文件列表
  final Map<String, List<ElUploadedFile>> files;

  /// 读取单个字段值，不存在返回 null
  String? field(String name) {
    final values = fields[name];
    return (values != null && values.isNotEmpty) ? values.first : null;
  }

  /// 读取同名字段的全部值，不存在返回空列表
  List<String> fieldsOf(String name) => fields[name] ?? [];

  /// 读取单个上传文件，不存在返回 null
  ElUploadedFile? file(String name) {
    final list = files[name];
    return (list != null && list.isNotEmpty) ? list.first : null;
  }

  /// 读取同名的全部上传文件，不存在返回空列表
  List<ElUploadedFile> filesOf(String name) => files[name] ?? [];

  /// 是否存在该名字的字段或文件
  bool has(String name) => fields.containsKey(name) || files.containsKey(name);
}

/// 上传的文件，字节已全量载入内存
class ElUploadedFile {
  /// 创建上传文件
  const ElUploadedFile({
    required this.filename,
    required this.originalFilename,
    required this.contentType,
    required this.bytes,
  });

  /// 清洗后的文件名（已去除路径，安全用于存储）
  final String filename;

  /// 客户端原始文件名（可能含路径/危险字符，不要直接用于存储）
  final String? originalFilename;

  /// MIME 类型，未指定时为 application/octet-stream
  final String contentType;

  /// 文件内容
  final List<int> bytes;

  /// 文件大小（字节）
  int get size => bytes.length;

  /// 保存到 [path]，覆盖已存在文件
  Future<void> saveTo(String path) async {
    await File(path).writeAsBytes(bytes);
  }

  /// 按 [encoding] 解码为字符串（默认 UTF-8）
  String asString([Encoding encoding = utf8]) => encoding.decode(bytes);
}

/// [ElRequest] 的 multipart 解析扩展
extension ElMultipartRequest on ElRequest {
  /// 解析 multipart/form-data 请求体。
  ///
  /// - [maxFileSize]：单个文件大小上限（字节）
  /// - [maxTotalSize]：总上传大小上限（字节）
  /// - [allowedMimeTypes]：允许的 MIME 类型，支持通配（如 `image/*`）
  ///
  /// Content-Type 不是 multipart/form-data 或缺少 boundary 时抛 [FormatException]；
  /// 超过大小/类型限制时抛 [Exception]。
  Future<ElMultipartFormData> multipart({int? maxFileSize, int? maxTotalSize, List<String>? allowedMimeTypes}) async {
    final contentType = headers['content-type'] ?? '';
    final mediaType = contentType.split(';').first.trim().toLowerCase();
    if (mediaType != 'multipart/form-data') {
      throw FormatException(
        'ElServer Error: 期望 Content-Type 为 multipart/form-data，当前为 ${contentType.isEmpty ? '(empty)' : contentType}',
      );
    }
    final boundary = _extractBoundary(contentType);
    final body = await bytes();
    return _parseMultipart(
      body,
      boundary,
      maxFileSize: maxFileSize,
      maxTotalSize: maxTotalSize,
      allowedMimeTypes: allowedMimeTypes,
    );
  }

  /// 从 Content-Type 提取 boundary，校验合法性（RFC 2046）
  String _extractBoundary(String contentType) {
    final parts = contentType.split(';');
    final boundaryPart = parts.firstWhere((part) => part.trim().startsWith('boundary='), orElse: () => '').trim();
    if (boundaryPart.isEmpty) {
      throw FormatException('ElServer Error: multipart 缺少 boundary 参数');
    }
    var boundary = boundaryPart.substring('boundary='.length).trim();
    if (boundary.startsWith('"') && boundary.endsWith('"') && boundary.length >= 2) {
      boundary = boundary.substring(1, boundary.length - 1);
    }
    if (boundary.isEmpty) {
      throw FormatException('ElServer Error: boundary 不能为空');
    }
    if (boundary.length > 70) {
      throw FormatException('ElServer Error: boundary 长度超过 70');
    }
    return boundary;
  }
}

/// 搜索 [pattern] 在 [bytes] 中从 [start] 起的首次出现位置，未找到返回 -1
/// 解析 multipart body 字节流
ElMultipartFormData _parseMultipart(
  Uint8List body,
  String boundary, {
  int? maxFileSize,
  int? maxTotalSize,
  List<String>? allowedMimeTypes,
}) {
  final delimiter = utf8.encode('--$boundary');
  final fields = <String, List<String>>{};
  final files = <String, List<ElUploadedFile>>{};
  var totalSize = 0;

  var offset = 0;
  while (true) {
    final start = _indexOf(body, delimiter, offset);
    if (start < 0) break;

    var pos = start + delimiter.length;
    // 结束标记 '--'
    if (pos + 1 < body.length && body[pos] == 0x2D && body[pos + 1] == 0x2D) break;

    // 跳过 boundary 后的换行
    if (pos + 1 < body.length && body[pos] == 0x0D && body[pos + 1] == 0x0A) {
      pos += 2;
    } else if (pos < body.length && body[pos] == 0x0A) {
      pos += 1;
    }

    // 头部区：以空行（\r\n\r\n）结束
    final headerEnd = _indexOf(body, const [0x0D, 0x0A, 0x0D, 0x0A], pos);
    if (headerEnd < 0) {
      throw FormatException('ElServer Error: multipart part 缺少头部结束');
    }
    final headerBlock = utf8.decode(body.sublist(pos, headerEnd));
    final contentStart = headerEnd + 4; // '\r\n\r\n'

    // 内容区：到下一个 boundary（去掉尾部 '\r\n'）
    final next = _indexOf(body, delimiter, contentStart);
    if (next < 0) {
      throw FormatException('ElServer Error: multipart part 缺少结束边界');
    }
    var contentEnd = next;
    if (contentEnd >= 2 && body[contentEnd - 2] == 0x0D && body[contentEnd - 1] == 0x0A) {
      contentEnd -= 2;
    }
    final content = body.sublist(contentStart, contentEnd);

    totalSize += content.length;
    if (maxTotalSize != null && totalSize > maxTotalSize) {
      throw Exception('ElServer Error: 上传总大小超过限制 $maxTotalSize 字节');
    }

    final name = _dispositionValue(headerBlock, 'name');
    final originalFilename = _dispositionValue(headerBlock, 'filename');
    if (name == null || name.isEmpty) {
      throw FormatException('ElServer Error: multipart part 缺少 name 参数');
    }

    if (originalFilename != null) {
      // 文件 part
      if (maxFileSize != null && content.length > maxFileSize) {
        throw Exception('ElServer Error: 文件 "$originalFilename" 超过大小限制 $maxFileSize 字节');
      }
      final mime = _headerValue(headerBlock, 'content-type') ?? 'application/octet-stream';
      if (allowedMimeTypes != null && !_mimeAllowed(mime, allowedMimeTypes)) {
        throw Exception('ElServer Error: 文件 "$originalFilename" 的 MIME 类型 $mime 不允许');
      }
      final filename = _sanitizeFilename(originalFilename);
      files
          .putIfAbsent(name, () => [])
          .add(
            ElUploadedFile(filename: filename, originalFilename: originalFilename, contentType: mime, bytes: content),
          );
    } else {
      fields.putIfAbsent(name, () => []).add(utf8.decode(content));
    }

    offset = next;
  }

  return ElMultipartFormData(fields: fields, files: files);
}

/// 搜索 [pattern] 在 [bytes] 中从 [start] 起的首次出现位置，未找到返回 -1
int _indexOf(Uint8List bytes, List<int> pattern, int start) {
  outer:
  for (var i = start; i <= bytes.length - pattern.length; i++) {
    for (var j = 0; j < pattern.length; j++) {
      if (bytes[i + j] != pattern[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/// 从 part 头部取 Content-Disposition 参数值：`name="xxx"` / `filename="yyy"`，
/// 同时兼容无引号的 token 形式
String? _dispositionValue(String headerBlock, String key) {
  final line = headerBlock
      .split('\r\n')
      .firstWhere((l) => l.trimLeft().toLowerCase().startsWith('content-disposition'), orElse: () => '');
  if (line.isEmpty) return null;
  final quoted = RegExp('$key="([^"]*)"').firstMatch(line);
  if (quoted != null) return quoted.group(1);
  final bare = RegExp('$key=([^;\\s]+)').firstMatch(line);
  return bare?.group(1);
}

/// 从 part 头部取指定头（如 content-type）的值
String? _headerValue(String headerBlock, String key) {
  for (final line in headerBlock.split('\r\n')) {
    final idx = line.indexOf(':');
    if (idx < 0) continue;
    if (line.substring(0, idx).trim().toLowerCase() == key) {
      return line.substring(idx + 1).trim();
    }
  }
  return null;
}

/// 清洗文件名：去掉路径部分，空名回退为 'file'
String _sanitizeFilename(String filename) {
  var name = p.basename(filename.replaceAll('\\', '/'));
  if (name.isEmpty || name == '.' || name == '..') name = 'file';
  return name;
}

/// MIME 类型匹配：支持精确（image/png）与通配（image/*）
bool _mimeAllowed(String mime, List<String> patterns) {
  final base = mime.split(';').first.trim().toLowerCase();
  for (final pattern in patterns) {
    final p = pattern.trim().toLowerCase();
    if (p == base) return true;
    if (p.endsWith('/*') && base.startsWith(p.substring(0, p.length - 1))) return true;
  }
  return false;
}

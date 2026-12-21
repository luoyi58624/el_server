import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:el_server/el_server.dart';
import 'package:path/path.dart' as p;

import '../core/body.dart' show ElBodyLimit;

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

  /// 已去除目录的客户端文件名。落盘时仍应使用服务器生成的路径。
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
  /// - [maxTotalSize]：完整请求体上限（含边界和头，字节），只能收紧服务端限制
  /// - [allowedMimeTypes]：允许的 MIME 类型，支持通配（如 `image/*`）
  ///
  /// 格式错误返回 400，超限返回 413，不支持的媒体类型返回 415。
  Future<ElMultipartFormData> multipart({int? maxFileSize, int? maxTotalSize, List<String>? allowedMimeTypes}) async {
    final fields = <String, List<String>>{};
    final files = <String, List<ElUploadedFile>>{};
    await for (final part in multipartStream(
      maxFileSize: maxFileSize,
      maxTotalSize: maxTotalSize,
      allowedMimeTypes: allowedMimeTypes,
    )) {
      final filename = part.filename;
      if (filename == null) {
        final value = await part.text();
        fields.putIfAbsent(part.name, () => []).add(value);
      } else {
        final bytes = BytesBuilder(copy: false);
        await part.read().forEach(bytes.add);
        files
            .putIfAbsent(part.name, () => [])
            .add(
              ElUploadedFile(
                filename: filename,
                originalFilename: part.originalFilename,
                contentType: part.contentType,
                bytes: bytes.takeBytes(),
              ),
            );
      }
    }
    return ElMultipartFormData(fields: fields, files: files);
  }

  /// 顺序读取表单各部分，文件不会预先载入内存。必须在当前循环内等待 read() 消费完成。
  /// 跳过的部分自动排空，仍执行大小限制。请完整遍历以确认结束边界和总大小。
  Stream<ElMultipartPart> multipartStream({
    int? maxFileSize,
    int? maxTotalSize,
    List<String>? allowedMimeTypes,
  }) async* {
    if (mediaType != 'multipart/form-data') throw ElHttpException(415, 'Expected multipart/form-data');
    if (maxFileSize != null) RangeError.checkNotNegative(maxFileSize, 'maxFileSize');
    if (maxTotalSize != null) body.restrictTo(maxTotalSize, declaredLength: raw?.contentLength);
    try {
      final boundary = _extractBoundary(headers['content-type']!);
      final reader = _MultipartReader(body.read(), boundary);
      try {
        await reader.begin();
        while (!reader.done) {
          final block = await reader.headers();
          final name = _dispositionValue(block, 'name');
          if (name == null || name.isEmpty) throw const FormatException();
          final filename = _dispositionValue(block, 'filename');
          final type =
              _headerValue(block, 'content-type') ?? (filename == null ? 'text/plain' : 'application/octet-stream');
          if (filename != null && allowedMimeTypes != null && !_mimeAllowed(type, allowedMimeTypes)) {
            throw ElHttpException(415, 'Unsupported file type');
          }
          final part = ElMultipartPart._(name, filename, type, reader, filename == null ? null : maxFileSize);
          yield part;
          if (!part._started) await part.read().drain<void>();
          if (!part._finished) throw StateError('请在读取下一个 part 前完整消费当前 part');
        }
        // 结束边界后的附加字节也计入总大小上限。
        while (await reader.input.moveNext()) {}
      } finally {
        await reader.input.cancel();
      }
    } on FormatException {
      throw ElHttpException(400, 'Invalid multipart body');
    }
  }

  /// 从 Content-Type 提取 boundary，校验合法性（RFC 2046）
  String _extractBoundary(String contentType) {
    final String? boundary;
    try {
      boundary = ContentType.parse(contentType).parameters['boundary'];
    } on HttpException {
      throw const FormatException('无效的 multipart Content-Type');
    }
    if (boundary == null || boundary.isEmpty || boundary.length > 70 || boundary.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('无效的 multipart boundary');
    }
    return boundary;
  }
}

/// 当前表单部分，仅在 multipartStream 当前迭代内有效。
final class ElMultipartPart {
  ElMultipartPart._(this.name, this.originalFilename, this.contentType, this._reader, this._limit);

  final String name;
  final String? originalFilename;
  final String contentType;
  final _MultipartReader _reader;
  final int? _limit;
  bool _started = false;
  bool _finished = false;

  /// 清除路径后的客户端文件名。服务端落盘应另行生成文件名。
  String? get filename => originalFilename == null ? null : _sanitizeFilename(originalFilename!);

  /// 一次性字节流。落盘时也可以使用 [saveTo]。
  Stream<List<int>> read() async* {
    if (_started) throw StateError('part 只能读取一次');
    _started = true;
    var size = 0;
    await for (final chunk in _reader.content()) {
      size += chunk.length;
      if (_limit != null && size > _limit) throw ElHttpException(413, 'File Too Large');
      yield chunk;
    }
    _finished = true;
  }

  /// 逐块写入新文件，返回字节数。拒绝覆盖已有文件，当前部分失败则删除半成品。
  /// 若后续部分失败，调用方仍需按业务需要清理本次已完成的文件。
  Future<int> saveTo(String path) async {
    final file = await File(path).create(exclusive: true);
    try {
      final output = await file.open(mode: FileMode.write);
      try {
        var size = 0;
        await for (final chunk in read()) {
          await output.writeFrom(chunk);
          size += chunk.length;
        }
        return size;
      } finally {
        await output.close();
      }
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  /// 将当前字段完整解码为 UTF-8；大文件请使用 read()。
  Future<String> text() async {
    try {
      return await utf8.decodeStream(read());
    } on FormatException {
      throw ElHttpException(400, 'Invalid multipart text');
    }
  }
}

/// 仅保留当前块和可能跨块的分隔符前缀；通过 StreamIterator 让下游写入速度控制上游。
final class _MultipartReader {
  _MultipartReader(Stream<List<int>> stream, String boundary)
    : input = StreamIterator(stream),
      delimiter = utf8.encode('\r\n--$boundary');

  final StreamIterator<List<int>> input;
  final List<int> delimiter;
  Uint8List _buffer = Uint8List.fromList([13, 10]);
  bool done = false;

  Future<void> _more() async {
    if (!await input.moveNext()) throw ElHttpException(400, 'Incomplete multipart body');
    final chunk = input.current;
    if (_buffer.isEmpty && chunk is Uint8List) {
      _buffer = chunk;
      return;
    }
    final bytes = Uint8List(_buffer.length + chunk.length);
    bytes.setAll(0, _buffer);
    bytes.setAll(_buffer.length, chunk);
    _buffer = bytes;
  }

  void _skip(int n) => _buffer = Uint8List.sublistView(_buffer, n);

  bool _boundary() {
    final offset = delimiter.length;
    final end = _buffer[offset] == 45 && _buffer[offset + 1] == 45;
    if (!end && !(_buffer[offset] == 13 && _buffer[offset + 1] == 10)) return false;
    done = end;
    _skip(offset + 2);
    return true;
  }

  Future<void> begin() async {
    while (_buffer.length < delimiter.length + 2) {
      await _more();
    }
    if (_indexOf(_buffer, delimiter) != 0 || !_boundary()) throw const FormatException();
  }

  Future<String> headers() async {
    final header = BytesBuilder();
    while (true) {
      final end = _indexOf(_buffer, const [13, 10, 13, 10]);
      // 保留可能跨块的 CRLFCRLF 前缀；避免每收到一个小块就复制整个头。
      final count = end < 0 ? _buffer.length - 3 : end;
      if (header.length + count > 16384) throw ElHttpException(413, 'Multipart headers too large');
      if (count > 0) {
        header.add(Uint8List.sublistView(_buffer, 0, count));
        _skip(count);
      }
      if (end >= 0) {
        _skip(4);
        return utf8.decode(header.takeBytes());
      }
      await _more();
    }
  }

  Stream<List<int>> content() async* {
    while (true) {
      final index = _indexOf(_buffer, delimiter);
      if (index == 0) {
        while (_buffer.length < delimiter.length + 2) {
          await _more();
        }
        if (_boundary()) return;
      }
      // 伪分隔符属于文件内容；若没有完整匹配，只输出不可能属于边界的字节。
      var count = index == 0 ? 1 : index;
      if (index < 0) {
        count = (_buffer.length - delimiter.length + 1).clamp(0, _buffer.length);
        while (count < _buffer.length && _buffer[count] != delimiter.first) {
          count++;
        }
      }
      if (count > 0) {
        final chunk = Uint8List.sublistView(_buffer, 0, count);
        _skip(count);
        yield chunk;
      }
      if (index < 0) await _more();
    }
  }
}

int _indexOf(Uint8List bytes, List<int> pattern) {
  outer:
  for (var i = 0; i <= bytes.length - pattern.length; i++) {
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
  final line = _headerValue(headerBlock, 'content-disposition');
  if (line == null) return null;
  final match = RegExp(';\\s*$key\\s*=\\s*(?:"([^"]*)"|([^;\\s"]+))', caseSensitive: false).firstMatch(line);
  return match?.group(1) ?? match?.group(2);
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

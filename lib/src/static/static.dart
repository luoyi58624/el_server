import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

/// 点文件（以 `.` 开头的文件）处理策略
enum DotFiles {
  /// 忽略：跳过并交给后续处理（默认）
  ignore,

  /// 拒绝：返回 403
  deny,

  /// 允许访问
  allow,
}

/// 静态文件服务中间件：将 [root] 目录下的文件以流式响应返回，
/// 未命中的请求调用 next() 交给后续路由（如自定义 404）。
///
/// **安全**：
/// - 路径穿越防护：拒绝包含 `..` 的请求路径
/// - 点文件保护：默认忽略 `.env` / `.git` 等敏感文件
///
/// ```dart
/// final app = ElServer()..use(serveStatic('public'));
///
/// // 挂载到 URL 前缀 + 目录索引
/// app.use(serveStatic('public', path: '/static', index: 'index.html'));
/// ```
///
/// [cacheControl] 默认为 no-cache，客户端可以缓存但必须先重新验证。
/// GET 支持单段字节范围。多段或格式不正确的 Range 回退到完整文件。
ElMiddleware serveStatic(
  String root, {
  String? path,
  String? index,
  DotFiles dotFiles = DotFiles.ignore,
  String cacheControl = 'no-cache',
}) {
  final normalizedRoot = p.normalize(p.absolute(root));
  final prefix = path == null ? const <String>[] : path.split('/').where((part) => part.isNotEmpty).toList();
  return (c, next) async {
    if (c.method != 'GET' && c.method != 'HEAD') return next();
    final parts = c.req.uri.pathSegments;
    if (parts.length < prefix.length) return next();
    for (var i = 0; i < prefix.length; i++) {
      if (parts[i] != prefix[i]) return next();
    }

    final segments = parts.skip(prefix.length).where((s) => s.isNotEmpty).toList();
    for (final segment in segments) {
      if (segment == '..' ||
          segment.contains('/') ||
          segment.contains('\\') ||
          segment.contains('\x00') ||
          (Platform.isWindows && segment.contains(':'))) {
        return next();
      }
      if (segment.startsWith('.')) {
        if (dotFiles == DotFiles.ignore) return next();
        if (dotFiles == DotFiles.deny) return c.text('Forbidden', statusCode: 403);
      }
    }

    var file = File(p.joinAll([normalizedRoot, ...segments]));
    var stat = await file.stat();
    if (stat.type == FileSystemEntityType.directory && index != null) {
      file = File(p.join(file.path, index));
      stat = await file.stat();
    }
    if (stat.type != FileSystemEntityType.file) return next();
    return _StaticFile(file, stat).respond(c, cacheControl);
  };
}

/// 元数据只用于弱比较，不为每次请求读取整个文件计算摘要。
final class _StaticFile {
  _StaticFile(this.file, FileStat stat)
    : size = stat.size,
      modified = HttpDate.format(stat.modified.toUtc()),
      etag = 'W/"${stat.size.toRadixString(16)}-${stat.modified.microsecondsSinceEpoch.toRadixString(16)}"';

  final File file;
  final int size;
  final String modified;
  final String etag;

  ElResponse respond(ElContext c, String cacheControl) {
    final headers = {'cache-control': cacheControl, 'etag': etag, 'last-modified': modified, 'accept-ranges': 'bytes'};
    if (_notModified(c.headers)) return c.body(null, statusCode: 304, headers: headers);

    headers['content-type'] = lookupMimeType(file.path) ?? 'application/octet-stream';
    final ifRange = c.headers['if-range'];
    // 弱 ETag 不满足 If-Range 的强比较要求，只有日期精确匹配时才允许续传。
    if (c.method == 'GET' && c.headers.containsKey('range') && (ifRange == null || ifRange == modified)) {
      final ranges = c.headers.getAll('range');
      final range = ranges.length == 1 ? _range(ranges.single) : null;
      if (range != null) {
        final (start, end) = range;
        if (start >= size) {
          headers['content-range'] = 'bytes */$size';
          return c.body(null, statusCode: 416, headers: headers);
        }
        headers['content-range'] = 'bytes $start-$end/$size';
        headers['content-length'] = '${end - start + 1}';
        return c.stream(file.openRead(start, end + 1), statusCode: 206, headers: headers);
      }
    }

    headers['content-length'] = '$size';
    if (c.method == 'HEAD') return c.body(null, headers: headers);
    return c.stream(file.openRead(), headers: headers);
  }

  bool _notModified(ElHeaders headers) {
    // If-None-Match 存在时必须忽略 If-Modified-Since。
    if (headers.containsKey('if-none-match')) {
      for (final value in headers.getAll('if-none-match')) {
        for (final item in value.split(',')) {
          final tag = item.trim();
          if (tag == '*' || tag == etag || tag == etag.substring(2)) return true;
        }
      }
      return false;
    }
    final since = headers['if-modified-since'];
    if (since == null) return false;
    try {
      return !HttpDate.parse(modified).isAfter(HttpDate.parse(since));
    } on HttpException {
      return false;
    } on FormatException {
      return false;
    }
  }

  /// 闭区间。null 表示忽略 Range，start == size 表示无法满足。
  (int, int)? _range(String header) {
    final match = _byteRange.firstMatch(header.trim());
    if (match == null) return null;
    final first = match[1]!;
    final last = match[2]!;
    if (first.isEmpty && last.isEmpty) return null;
    if (first.isEmpty) {
      final suffix = int.tryParse(last) ?? size;
      return (size - suffix.clamp(0, size), size - 1);
    }
    final start = int.tryParse(first) ?? size;
    final end = last.isEmpty ? null : int.tryParse(last);
    if (end != null && end < start) return null;
    return (start, end == null || end >= size ? size - 1 : end);
  }

  static final _byteRange = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false);
}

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
ElMiddleware serveStatic(String root, {String? path, String? index, DotFiles dotFiles = DotFiles.ignore}) {
  final normalizedRoot = p.normalize(p.absolute(root));
  return (c, next) async {
    var requestPath = c.path;
    if (path != null) {
      if (!requestPath.startsWith(path)) return next();
      requestPath = requestPath.substring(path.length);
    }

    // 拆段并拒绝路径穿越
    final segments = requestPath.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.any((s) => s == '..')) return next();

    // 点文件策略
    final fileName = segments.isEmpty ? '' : segments.last;
    if (fileName.startsWith('.')) {
      switch (dotFiles) {
        case DotFiles.ignore:
          return next();
        case DotFiles.deny:
          return c.text('Forbidden', statusCode: 403);
        case DotFiles.allow:
          break;
      }
    }

    var file = File(p.joinAll([normalizedRoot, ...segments]));
    final type = await _entityType(file);
    if (type == FileSystemEntityType.directory) {
      if (index == null) return next();
      file = File(p.join(file.path, index));
      if (await _entityType(file) != FileSystemEntityType.file) return next();
    } else if (type != FileSystemEntityType.file) {
      return next();
    }

    return c.stream(
      file.openRead(),
      headers: {'content-type': lookupMimeType(file.path) ?? 'application/octet-stream'},
    );
  };
}

Future<FileSystemEntityType> _entityType(File file) async {
  try {
    return await file.stat().then((stat) => stat.type);
  } catch (_) {
    return FileSystemEntityType.notFound;
  }
}

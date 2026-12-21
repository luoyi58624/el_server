import 'package:crypto/crypto.dart';
import 'package:el_server/el_server.dart';

import '../core/response.dart' show ElResponseEncoding;

/// 为 GET/HEAD 的内存响应生成弱 ETag。保留已有标签，不读取流式正文。
/// 与 gzip 同用时先注册 compress() 再注册 etag()。
ElMiddleware etag() {
  final tags = RegExp(r'(?:^|,)\s*(?:W/)?("[^"]*"|\*)\s*(?=,|$)');
  return (c, next) async {
    final response = await next();
    if ((c.method != 'GET' && c.method != 'HEAD') ||
        response.statusCode != 200 ||
        response.body.contentLength == null) {
      return response;
    }
    final headers = response.headers;
    var tag = headers['etag'];
    if (tag == null) {
      final bytes = await response.bufferedBytes();
      tag = 'W/"${sha256.convert(bytes)}"';
      headers['etag'] = tag;
    }
    final value = tag.startsWith('W/') ? tag.substring(2) : tag;
    for (final line in c.headers.getAll('if-none-match')) {
      if (tags.allMatches(line).any((m) => m[1] == '*' || m[1] == value)) {
        response.notModified();
        break;
      }
    }
    return response;
  };
}

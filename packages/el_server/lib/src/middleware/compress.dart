import 'dart:io';

import 'package:el_server/el_server.dart';

import '../core/response.dart' show ElResponseEncoding;

/// 在客户端接受 gzip 时压缩文本、JSON、XML 等响应。
/// [minSize] 以字节计，长度未知的流直接分块压缩。跳过 SSE、范围响应及已有编码的内容。
ElMiddleware compress({int minSize = 1024}) {
  RangeError.checkNotNegative(minSize, 'minSize');
  final quality = RegExp(r'^q\s*=\s*(0(?:\.\d{0,3})?|1(?:\.0{0,3})?)$');

  bool acceptsGzip(ElHeaders headers) {
    double? gzipWeight, wildcard, identity;
    for (final item in _tokens(headers, 'accept-encoding')) {
      final parts = item.split(';');
      final weight = parts.length == 1
          ? 1.0
          : double.tryParse(quality.firstMatch(parts[1].trim())?.group(1) ?? '') ?? 0.0;
      switch (parts.first.trim()) {
        case 'gzip':
          gzipWeight = weight;
        case '*':
          wildcard = weight;
        case 'identity':
          identity = weight;
      }
    }
    // 显式 gzip 优先于通配符，不能让 * 覆盖 gzip;q=0。
    final accepted = gzipWeight ?? wildcard ?? 0;
    return accepted > 0 && accepted >= (identity ?? 0);
  }

  return (c, next) async {
    final response = await next();
    final h = response.headers;
    final status = response.statusCode;
    if (status < 200 ||
        status == 204 ||
        status == 205 ||
        status == 206 ||
        h.containsKey('content-encoding') ||
        h.containsKey('content-range') ||
        _tokens(h, 'cache-control').contains('no-transform')) {
      return response;
    }
    final type = h['content-type']?.split(';').first.trim().toLowerCase() ?? '';
    if (type == 'text/event-stream' ||
        !(type.startsWith('text/') ||
            type.endsWith('+json') ||
            type.endsWith('+xml') ||
            const {'application/json', 'application/xml', 'application/javascript'}.contains(type))) {
      return response;
    }
    final length = int.tryParse(h['content-length'] ?? '') ?? response.body.contentLength;
    if (status != 304 && length != null && (length == 0 || length < minSize)) return response;

    // 即使本次返回原文，缓存也必须区分不同的 Accept-Encoding。
    final vary = _tokens(h, 'vary');
    if (!vary.contains('*') && !vary.contains('accept-encoding')) {
      h['vary'] = [...h.getAll('vary'), 'Accept-Encoding'].join(', ');
    }
    if (status == 304 || !acceptsGzip(c.headers) || _tokens(c.headers, 'cache-control').contains('no-transform')) {
      return response;
    }
    h.remove('content-length');
    h['content-encoding'] = 'gzip';
    final tag = h['etag'];
    if (tag != null && tag.startsWith('"')) h['etag'] = 'W/$tag';
    response.encodeBody(gzip.encoder);
    return response;
  };
}

Iterable<String> _tokens(ElHeaders headers, String name) =>
    headers.getAll(name).expand((value) => value.toLowerCase().split(',')).map((part) => part.trim());

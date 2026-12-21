import 'package:el_server/el_server.dart';

/// 对非 GET/HEAD/OPTIONS 请求校验来源，Origin 缺失时才回退到 Referer。
/// 默认仅允许直连请求的同源地址。部署在网关后可显式指定完整的可信来源列表（含端口）。
ElMiddleware csrf({List<String>? origins}) {
  String? originOf(String value, {bool referer = false}) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (!referer && (uri.path.isNotEmpty || uri.hasQuery))) {
      return null;
    }
    return uri.origin;
  }

  final allowed = origins?.map((s) => originOf(s) ?? (throw ArgumentError.value(s, 'origins'))).toSet();
  return (c, next) {
    if (const {'GET', 'HEAD', 'OPTIONS'}.contains(c.method)) return next();
    final fromReferer = !c.headers.containsKey('origin');
    final values = c.headers.getAll(fromReferer ? 'referer' : 'origin');
    final origin = values.length == 1 ? originOf(values.single, referer: fromReferer) : null;
    final target = c.req.uri;
    if (origin == null ||
        !(allowed?.contains(origin) ??
            (target.hasAuthority &&
                (target.scheme == 'http' || target.scheme == 'https') &&
                target.origin == origin))) {
      return c.text('Forbidden', statusCode: 403);
    }
    return next();
  };
}

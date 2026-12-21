import 'package:el_server/el_server.dart';

import '../core/context.dart' show ElContextDispatch;

/// 为响应补齐通用浏览器安全头，不覆盖业务显式设置的值。
/// HSTS 和 CSP 需要结合部署环境配置，不默认启用。
ElMiddleware secureHeaders({Map<String, String> headers = const {}}) {
  final defaults = ElHeaders({
    'x-content-type-options': 'nosniff',
    'x-frame-options': 'SAMEORIGIN',
    'referrer-policy': 'strict-origin-when-cross-origin',
    'cross-origin-opener-policy': 'same-origin',
  })..addAll(headers);
  return (c, next) {
    c.defaultHeaders(defaults);
    return next();
  };
}

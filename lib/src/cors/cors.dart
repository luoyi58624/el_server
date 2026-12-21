import 'package:el_server/el_server.dart';

/// CORS 配置。
///
/// [origin] 支持四种形态：
/// - `'*'`：允许全部来源（默认）
/// - `String`：单个来源，与请求 Origin 一致才放行
/// - `List<String>`：多个来源
/// - `bool Function(String)`：自定义校验函数，返回 true 放行
class CorsOptions {
  const CorsOptions({
    this.origin = '*',
    this.allowMethods = const ['GET', 'HEAD', 'PUT', 'POST', 'DELETE', 'PATCH', 'OPTIONS'],
    this.allowHeaders = const ['*'],
    this.exposeHeaders = const [],
    this.credentials = false,
    this.maxAge,
  });

  /// 允许的来源
  final Object? origin;

  /// 预检允许的 HTTP 方法
  final List<String> allowMethods;

  /// 预检允许的请求头，`'*'` 表示全部
  final List<String> allowHeaders;

  /// 暴露给浏览器的响应头
  final List<String> exposeHeaders;

  /// 是否允许携带凭证（Cookie / Authorization）。
  ///
  /// 为 true 时 [origin] 为 `'*'` 也会回显具体来源（浏览器规范要求）。
  final bool credentials;

  /// 预检结果缓存秒数
  final int? maxAge;
}

/// 创建 CORS 中间件。
///
/// ```dart
/// final app = ElServer()..use(cors());
///
/// // 限定来源 + 凭证
/// app.use(cors(CorsOptions(
///   origin: 'https://example.com',
///   credentials: true,
/// )));
/// ```
ElMiddleware cors({CorsOptions options = const CorsOptions()}) {
  return (c, next) async {
    final requestOrigin = c.headers['origin'];
    if (requestOrigin == null) return next();

    final resolved = _resolveOrigin(options.origin, requestOrigin);
    final isPreflight = c.method == 'OPTIONS' && c.headers['access-control-request-method'] != null;

    if (resolved != null) {
      if (options.credentials) {
        // 凭证模式下必须回显具体来源
        c.header('access-control-allow-origin', requestOrigin);
        c.header('vary', 'Origin');
        c.header('access-control-allow-credentials', 'true');
      } else {
        c.header('access-control-allow-origin', resolved);
      }
    }
    if (options.exposeHeaders.isNotEmpty) {
      c.header('access-control-expose-headers', options.exposeHeaders.join(','));
    }

    if (isPreflight) {
      // 预检请求：直接 204 终结，不进入后续处理
      c.header('access-control-allow-methods', options.allowMethods.join(','));
      if (options.allowHeaders.isNotEmpty) {
        if (options.allowHeaders.length == 1 && options.allowHeaders.first == '*') {
          // '*' 通配：回显请求头，避免预检被浏览器拒绝
          final requested = c.headers['access-control-request-headers'];
          if (requested != null) {
            c.header('access-control-allow-headers', requested);
          }
        } else {
          c.header('access-control-allow-headers', options.allowHeaders.join(','));
        }
      }
      if (options.maxAge != null) {
        c.header('access-control-max-age', '${options.maxAge}');
      }
      c.body('', statusCode: 204);
      return;
    }

    return next();
  };
}

String? _resolveOrigin(Object? origin, String requestOrigin) {
  final o = origin ?? '*';
  if (o == '*') return '*';
  if (o is String) return o == requestOrigin ? o : null;
  if (o is List) return o.contains(requestOrigin) ? requestOrigin : null;
  if (o is bool Function(String)) return o(requestOrigin) ? requestOrigin : null;
  throw ArgumentError(
    'ElServer Error: CorsOptions.origin 必须是 String / List<String> / bool Function(String)，当前为 ${o.runtimeType}',
  );
}

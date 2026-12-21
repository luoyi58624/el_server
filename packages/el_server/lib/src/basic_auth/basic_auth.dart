import 'dart:convert';

import 'package:el_server/el_server.dart';

/// Basic Auth 配置。
///
/// ```dart
/// app.use(basicAuth(BasicAuthOptions(
///   verify: (username, password) async => username == 'admin' && password == 'secret',
///   excludedPaths: ['/health'],
/// )));
/// ```
class BasicAuthOptions {
  const BasicAuthOptions({required this.verify, this.realm = 'Restricted Area', this.excludedPaths = const []});

  /// 凭据校验函数（用户名 / 密码），返回 true 放行。
  ///
  /// 应与数据库或密码哈希比对，不要硬编码明文密码。
  final Future<bool> Function(String username, String password) verify;

  /// 认证领域，展示在浏览器登录框与 WWW-Authenticate 头中
  final String realm;

  /// 跳过鉴权的路径前缀（登录、健康检查等公开端点）
  final List<String> excludedPaths;
}

/// 创建 HTTP Basic Auth 中间件。
///
/// 校验通过后可用 `c.basicUsername` 读取用户名，失败返回 401
/// 并携带 `WWW-Authenticate: Basic realm="..."` 头。
ElMiddleware basicAuth(BasicAuthOptions options) {
  return (c, next) async {
    for (final path in options.excludedPaths) {
      if (c.path.startsWith(path)) return next();
    }

    String? username;
    String? password;
    final auth = c.headers['authorization'];
    if (auth != null && auth.startsWith('Basic ')) {
      try {
        // 标准 Base64（可能含 padding），normalize 兼容无 padding 形式
        final decoded = utf8.decode(base64Url.decode(base64Url.normalize(auth.substring(6))));
        final idx = decoded.indexOf(':');
        if (idx >= 0) {
          username = decoded.substring(0, idx);
          password = decoded.substring(idx + 1);
        }
      } catch (_) {
        // 无效 Base64 按未认证处理
      }
    }

    if (username == null || !(await options.verify(username, password ?? ''))) {
      c.header('www-authenticate', 'Basic realm="${options.realm}"');
      return c.text('Unauthorized', statusCode: 401);
    }

    c.write(ElBasicAuthContext._key, username);
    return next();
  };
}

/// 仅在本请求通过 Basic Auth 后提供用户名。
extension ElBasicAuthContext on ElContext {
  static final _key = ElKey<String>('basicUsername');

  String? get basicUsername => read(_key);
}

/// 生成 Basic Auth 请求头的值（`Basic base64(user:pass)`），测试/客户端辅助
String basicAuthHeader(String username, String password) {
  return 'Basic ${base64Url.encode(utf8.encode('$username:$password')).replaceAll('=', '')}';
}

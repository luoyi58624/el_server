import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:el_server/el_server.dart';

/// JWT 中间件配置。
///
/// 校验通过后默认可通过 `c.jwtPayload` 读取载荷：
/// ```dart
/// app.use(jwt(JwtOptions(secret: 'your-secret-key-at-least-32-chars')));
///
/// app.get('/profile', (c) {
///   final payload = c.jwtPayload;
///   return c.json({'userId': payload?['sub']});
/// });
/// ```
class JwtOptions {
  const JwtOptions({
    required this.secret,
    this.expiresIn,
    this.header = 'authorization',
    this.scheme = 'Bearer',
    this._payloadKey,
    this.excludedPaths = const [],
  });

  /// 签名密钥，至少 32 字符（RFC 7518）
  final String secret;

  /// 默认签发有效期（[ElJwt.sign] 未显式指定时使用）
  final Duration? expiresIn;

  /// 读取 token 的请求头，默认 authorization
  final String header;

  /// 认证方案，默认 Bearer
  final String scheme;

  static final _defaultKey = ElKey<Map<String, dynamic>>('jwtPayload');
  final ElKey<Map<String, dynamic>>? _payloadKey;

  /// 指定自定义键后，用 c.read(options.payloadKey) 读取该认证实例的载荷。
  ElKey<Map<String, dynamic>> get payloadKey => _payloadKey ?? _defaultKey;

  /// 跳过鉴权的路径前缀
  final List<String> excludedPaths;
}

/// HS256 JWT 签发与验证工具。
///
/// ```dart
/// final jwt = ElJwt('your-secret-key-at-least-32-chars');
/// final token = jwt.sign({'sub': 'user-1'}, expiresIn: Duration(hours: 1));
/// final payload = jwt.verify(token); // null 表示无效或过期
/// ```
class ElJwt {
  /// 创建 JWT 工具，[secret] 至少 32 字符
  ElJwt(this.secret) {
    if (secret.length < 32) {
      throw ArgumentError('ElServer Error: JWT secret 至少需要 32 个字符');
    }
  }

  /// 签名密钥
  final String secret;

  /// 签发 token：自动附加 iat（签发时间），[expiresIn] 非空时附加 exp（过期时间）
  String sign(Map<String, dynamic> claims, {Duration? expiresIn}) {
    final now = DateTime.now();
    final payload = <String, dynamic>{
      ...claims,
      'iat': now.millisecondsSinceEpoch ~/ 1000,
      if (expiresIn != null) 'exp': now.add(expiresIn).millisecondsSinceEpoch ~/ 1000,
    };
    final header = _encodeB64Url({'alg': 'HS256', 'typ': 'JWT'});
    final body = _encodeB64Url(payload);
    final signature = _hmac('$header.$body');
    return '$header.$body.$signature';
  }

  /// 验证 token：签名有效且未过期时返回 payload，否则返回 null
  Map<String, dynamic>? verify(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    if (!_constantTimeEquals(parts[2], _hmac('${parts[0]}.${parts[1]}'))) return null;

    Map<String, dynamic>? payload;
    try {
      payload = (_decodeB64Url(parts[1]) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }

    final exp = payload['exp'];
    if (exp is int && exp <= DateTime.now().millisecondsSinceEpoch ~/ 1000) return null;
    return payload;
  }

  String _hmac(String data) {
    final hmac = Hmac(sha256, utf8.encode(secret));
    return base64Url.encode(hmac.convert(utf8.encode(data)).bytes).replaceAll('=', '');
  }

  static String _encodeB64Url(Object data) {
    return base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
  }

  static dynamic _decodeB64Url(String data) {
    return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(data))));
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}

/// 创建 JWT 鉴权中间件。
///
/// 从 Authorization 头解析 `Bearer <token>`，校验失败返回 401；
/// [JwtOptions.excludedPaths] 内的路径直接放行。
ElMiddleware jwt(JwtOptions options) {
  final jwt = ElJwt(options.secret);
  return (c, next) async {
    for (final path in options.excludedPaths) {
      if (c.path.startsWith(path)) return next();
    }

    final auth = c.headers[options.header];
    final schemePrefix = '${options.scheme} ';
    final token = (auth != null && auth.startsWith(schemePrefix)) ? auth.substring(schemePrefix.length) : null;

    if (token == null) {
      c.header('www-authenticate', options.scheme);
      return c.text('Unauthorized', statusCode: 401);
    }

    final payload = jwt.verify(token);
    if (payload == null) {
      c.header('www-authenticate', options.scheme);
      return c.text('Unauthorized', statusCode: 401);
    }

    c.write(options.payloadKey, payload);
    return next();
  };
}

/// 默认 JWT 中间件写入的请求级载荷。
extension ElJwtContext on ElContext {
  Map<String, dynamic>? get jwtPayload => read(JwtOptions._defaultKey);
}

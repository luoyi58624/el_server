import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:el_server/el_server.dart';

/// 使用 HMAC-SHA256 绑定 Cookie 名与值。签名不加密，也不防止重放。
final class ElCookieSigner {
  /// [secret] 使用独立、高熵的随机密钥，UTF-8 编码后不少于 32 字节。
  ElCookieSigner(String secret) : _mac = Hmac(sha256, utf8.encode(secret)) {
    if (utf8.encode(secret).length < 32) throw ArgumentError('Cookie 签名密钥至少需要 32 字节');
  }

  final Hmac _mac;

  String _signature(String name, String data) => base64Url.encode(_mac.convert(utf8.encode('$name:$data')).bytes);

  /// 返回标准 Cookie，可继续设置 path、secure、sameSite 等属性后交给 c.cookie。
  Cookie sign(String name, String value) {
    final data = base64Url.encode(utf8.encode(value));
    return Cookie(name, '$data.${_signature(name, data)}');
  }

  /// 只接受唯一且验签成功的 Cookie。缺失、重名或格式异常均返回 null。
  String? read(ElRequest request, String name) {
    final cookies = request.cookies.where((cookie) => cookie.name == name);
    if (cookies.length != 1) return null;
    final token = cookies.single.value;
    final split = token.indexOf('.');
    if (split < 0) return null;
    final data = token.substring(0, split);
    final signature = token.substring(split + 1);
    final expected = _signature(name, data);
    if (signature.length != expected.length) return null;
    var difference = 0;
    for (var i = 0; i < expected.length; i++) {
      difference |= expected.codeUnitAt(i) ^ signature.codeUnitAt(i);
    }
    if (difference != 0) return null;
    try {
      return utf8.decode(base64Url.decode(data));
    } on FormatException {
      return null;
    }
  }
}

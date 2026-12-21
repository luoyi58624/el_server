import 'dart:io';

import 'package:el_server/el_server.dart';

/// 按可信代理解析出的客户端地址匹配 IPv4/IPv6 地址或 CIDR。拒绝优先，未知地址不放行。
ElMiddleware ipRestriction({List<String> allow = const [], List<String> deny = const []}) {
  final allowed = allow.map(_Network.parse).toList();
  final denied = deny.map(_Network.parse).toList();
  return (c, next) {
    final ip = c.req.ip;
    final address = ip == null ? null : InternetAddress.tryParse(ip);
    if (address == null ||
        denied.any((n) => n.contains(address)) ||
        (allowed.isNotEmpty && !allowed.any((n) => n.contains(address)))) {
      return c.text('Forbidden', statusCode: 403);
    }
    return next();
  };
}

final class _Network {
  _Network(this.bytes, this.bits);
  final List<int> bytes;
  final int bits;

  factory _Network.parse(String value) {
    final parts = value.split('/');
    final address = InternetAddress.tryParse(parts.first);
    if (address == null || parts.length > 2) throw ArgumentError.value(value, 'network');
    final bytes = address.rawAddress;
    final bits = parts.length == 1 ? bytes.length * 8 : int.tryParse(parts.last);
    if (bits == null || bits < 0 || bits > bytes.length * 8) throw ArgumentError.value(value, 'network');
    return _Network(bytes, bits);
  }

  bool contains(InternetAddress address) {
    final other = address.rawAddress;
    // 双栈监听器可能把 IPv4 对端表示成 ::ffff:a.b.c.d。
    final offset =
        bytes.length == 4 &&
            other.length == 16 &&
            other.take(10).every((b) => b == 0) &&
            other[10] == 255 &&
            other[11] == 255
        ? 12
        : 0;
    if (bytes.length + offset != other.length) return false;
    for (var i = 0; i * 8 < bits; i++) {
      final shift = (8 - (bits - i * 8)).clamp(0, 7);
      if (bytes[i] >> shift != other[i + offset] >> shift) return false;
    }
    return true;
  }
}

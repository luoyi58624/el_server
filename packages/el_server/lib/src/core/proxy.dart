part of 'request.dart';

/// 返回 true 表示信任该代理写入的转发信息。默认不信任任何代理。
typedef ElTrustProxy = bool Function(InternetAddress address);

/// 仅在分发前解析一次；从直连地址开始，向左逐跳验证代理链。
extension ElRequestDispatch on ElRequest {
  void resolveProxy(ElTrustProxy? trust) {
    _client = null;
    _protocol = null;
    _hostname = null;
    final peer = remoteAddress;
    if (trust == null || peer == null || !trust(peer)) return;

    final chain = _forwardedValues('x-forwarded-for');
    var hops = 0;
    for (final value in chain.reversed) {
      final address = InternetAddress.tryParse(value);
      // 不跳过畸形节点，避免继续读取更左侧的不可信信息。
      if (address == null) return;
      _client = address;
      hops++;
      if (!trust(address)) break;
    }
    // 允许直连代理只写协议和主机名；多值时从右侧选取与可信链对应的项。
    final depth = hops == 0 ? 1 : hops;
    final scheme = _forwardedAt('x-forwarded-proto', depth)?.toLowerCase();
    if (scheme == 'http' || scheme == 'https') _protocol = scheme;
    final host = _forwardedAt('x-forwarded-host', depth);
    if (host != null) _hostname = _parseHost(host);
  }

  List<String> _forwardedValues(String name) => [
    for (final line in headers.getAll(name))
      for (final value in line.split(',')) value.trim(),
  ];

  String? _forwardedAt(String name, int depth) {
    final values = _forwardedValues(name);
    if (values.length == 1) return values.single;
    return depth <= values.length ? values[values.length - depth] : null;
  }

  static final _authority = RegExp(r'^(?:[a-zA-Z0-9._-]+|\[[a-fA-F0-9:.]+\])(?::[0-9]{1,5})?$');

  static String? _parseHost(String value) {
    if (!_authority.hasMatch(value)) return null;
    final parsed = Uri.tryParse('http://$value');
    if (parsed == null || parsed.host.isEmpty || parsed.port > 65535) return null;
    return parsed.host;
  }
}

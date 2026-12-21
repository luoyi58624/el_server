import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  final peer = InternetAddress.loopbackIPv4;
  bool trusted(InternetAddress ip) => ip.isLoopback || ip.address == '192.0.2.10';
  final forwarded = ElHeaders({
    'X-Forwarded-For': '198.51.100.6, 203.0.113.8',
    'X-Forwarded-Proto': 'http, https, http',
    'X-Forwarded-Host': 'ignored.example, api.example:8443, local',
  })..add('X-Forwarded-For', '192.0.2.10');

  Future<ElRequest> inspect(ElServer app, Map<String, String> headers, {InternetAddress? address}) async {
    final request = ElRequest('GET', Uri.parse('http://internal:8080/'), headers: headers, remoteAddress: address);
    await app.handle(request);
    return request;
  }

  test('默认关闭；未提供直连地址或直连不可信时忽略转发信息', () async {
    final app = ElServer(trustProxy: trusted);
    for (final req in [
      await inspect(ElServer(), forwarded, address: peer),
      await inspect(app, forwarded),
      await inspect(app, forwarded, address: InternetAddress('192.0.2.40')),
    ]) {
      expect(req.ip, req.remoteAddress?.address);
      expect(req.protocol, 'http');
      expect(req.hostname, 'internal');
      expect(req.secure, isFalse);
    }
  });

  test('多行多跳从右向左，停在第一个不可信地址，主机名去端口', () async {
    final req = await inspect(ElServer(trustProxy: trusted), forwarded, address: peer);
    expect(req.ip, '203.0.113.8');
    expect(req.protocol, 'https');
    expect(req.hostname, 'api.example');
    expect(req.secure, isTrue);
    expect(req.uri.host, 'internal');
  });

  test('畸形节点不继续回溯，非法协议及非主机信息回退直连', () async {
    final app = ElServer(trustProxy: trusted);
    final broken = await inspect(app, {'x-forwarded-for': '198.51.100.1, invalid, 192.0.2.10'}, address: peer);
    expect(broken.ip, '192.0.2.10');
    final req = await inspect(app, {'x-forwarded-proto': 'file', 'x-forwarded-host': 'localhost/path'}, address: peer);
    expect(req.protocol, 'http');
    expect(req.hostname, 'internal');
  });

  test('支持 IPv6 客户端及带端口的 IPv6 主机名', () async {
    final req = await inspect(ElServer(trustProxy: trusted), {
      'x-forwarded-for': '2001:db8::9',
      'x-forwarded-host': '[2001:db8::1]:443',
      'x-forwarded-proto': 'HTTPS',
    }, address: peer);
    expect(req.ip, '2001:db8::9');
    expect(req.hostname, '2001:db8::1');
    expect(req.secure, isTrue);
  });

  test('真实连接从套接字识别直连地址，保持路径和查询的编码', () async {
    final app = ElServer(trustProxy: trusted)
      ..get(
        '/item/:id',
        (c) => c.text('${c.req.remoteAddress?.address} ${c.req.ip} ${c.req.protocol} ${c.path} ${c.req.uri.query}'),
      );
    final server = await app.serve(host: peer, port: 0);
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/item/a%2Fb?q=a%26b'));
      request.headers.set('x-forwarded-for', '203.0.113.1');
      request.headers.set('x-forwarded-proto', 'https');
      final res = await request.close();
      expect(await res.transform(utf8.decoder).join(), '127.0.0.1 203.0.113.1 https /item/a%2Fb q=a%26b');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

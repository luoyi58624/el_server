import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('字段名不区分大小写，读取首值，赋值覆盖，拷贝保留多值', () {
    final headers = ElHeaders({'X-Test': 'a'})..add('x-test', 'b');
    expect(headers['X-TEST'], 'a');
    expect(headers.containsKey('X-TEST'), isTrue);
    final copy = ElResponse.text('ok', headers: headers).headers;
    headers['x-Test'] = 'c';
    expect(headers.getAll('x-test'), ['c']);
    expect(copy.getAll('x-Test'), ['a', 'b']);
    expect(copy.remove('X-TEST'), 'a');
    expect(copy.containsKey('x-test'), isFalse);
    expect(ElResponse.text('ok', headers: {'Content-Type': 'custom'}).headers['content-type'], 'custom');
  });

  test('请求 Cookie 保留等号、空值和同名项；响应替换保留上下文的 Cookie', () async {
    late List<Cookie> incoming;
    final app = ElServer()
      ..use((c, next) async {
        c.cookie(Cookie('first', 'a')..httpOnly = true);
        await next();
        c.header('Set-Cookie', 'second=b');
        return c.text('replace');
      })
      ..get('/', (c) {
        incoming = c.req.cookies;
        return c.text('ok');
      });
    final res = await app.request('/', headers: ElHeaders({'Cookie': 'one=a=b; blank='})..add('COOKIE', 'one=two'));
    expect(incoming.map((e) => e.value), ['a=b', '', 'two']);
    final cookies = res.headers.getAll('Set-Cookie');
    expect(cookies, hasLength(2));
    expect(Cookie.fromSetCookieValue(cookies.first).httpOnly, isTrue);
    expect(cookies.last, 'second=b');
  });

  test('真实 HTTP 独立发送多个 Set-Cookie，Expires 逗号不拆分', () async {
    final app = ElServer()
      ..get('/', (c) {
        c.cookie(Cookie('first', c.req.cookies.single.value)..expires = DateTime.utc(2030));
        c.cookie(Cookie('second', 'two')..path = '/');
        return c.text('ok');
      });
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      req.cookies.add(Cookie('one', 'yes'));
      final res = await req.close();
      await res.drain<void>();
      expect(res.cookies.map((e) => e.value), ['yes', 'two']);
      expect(res.cookies.first.expires, DateTime.utc(2030));
      expect(res.cookies.last.path, '/');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

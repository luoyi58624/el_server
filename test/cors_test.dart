import 'dart:convert';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('无 Origin 头的请求不附加 CORS 响应头', () async {
    final app = ElServer()
      ..use(cors())
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x');
    expect(res.headers.containsKey('access-control-allow-origin'), isFalse);
  });

  test("origin '*' 放行全部来源", () async {
    final app = ElServer()
      ..use(cors())
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(res.headers['access-control-allow-origin'], '*');
  });

  test('预检请求 204 终结且不执行 handler', () async {
    var reached = false;
    final app = ElServer()
      ..use(cors(options: CorsOptions(maxAge: 3600)))
      ..get('/x', (c) async {
        reached = true;
        return c.text('ok');
      });
    final res = await app.handle(
      ElRequest(
        'OPTIONS',
        Uri.parse('http://localhost/x'),
        headers: {
          'origin': 'https://a.com',
          'access-control-request-method': 'POST',
          'access-control-request-headers': 'content-type',
        },
      ),
    );
    expect(res.statusCode, 204);
    expect(reached, isFalse);
    expect(res.headers['access-control-allow-methods'], contains('POST'));
    expect(res.headers['access-control-allow-headers'], contains('content-type'));
    expect(res.headers['access-control-max-age'], '3600');
  });

  test('普通请求不命中预检分支，只加 allow-origin', () async {
    final app = ElServer()
      ..use(cors())
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(res.headers['access-control-allow-origin'], '*');
    expect(res.headers.containsKey('access-control-allow-methods'), isFalse);
  });

  test('指定单个来源：不匹配时无 CORS 头', () async {
    final app = ElServer()
      ..use(cors(options: CorsOptions(origin: 'https://a.com')))
      ..get('/x', (c) => c.text('ok'));
    final ok = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(ok.headers['access-control-allow-origin'], 'https://a.com');

    final no = await app.request('/x', headers: {'origin': 'https://b.com'});
    expect(no.headers.containsKey('access-control-allow-origin'), isFalse);
  });

  test('多个来源列表', () async {
    final app = ElServer()
      ..use(cors(options: CorsOptions(origin: ['https://a.com', 'https://b.com'])))
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'origin': 'https://b.com'});
    expect(res.headers['access-control-allow-origin'], 'https://b.com');
  });

  test('函数校验来源', () async {
    final app = ElServer()
      ..use(cors(options: CorsOptions(origin: (String origin) => origin.endsWith('.example.com'))))
      ..get('/x', (c) => c.text('ok'));
    final ok = await app.request('/x', headers: {'origin': 'https://app.example.com'});
    expect(ok.headers['access-control-allow-origin'], 'https://app.example.com');

    final no = await app.request('/x', headers: {'origin': 'https://evil.com'});
    expect(no.headers.containsKey('access-control-allow-origin'), isFalse);
  });

  test('credentials 时回显具体来源并设置 allow-credentials', () async {
    final app = ElServer()
      ..use(cors(options: CorsOptions(credentials: true)))
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(res.headers['access-control-allow-origin'], 'https://a.com');
    expect(res.headers['access-control-allow-credentials'], 'true');
    expect(res.headers['vary'], 'Origin');
  });

  test('expose-headers 透出', () async {
    final app = ElServer()
      ..use(cors(options: CorsOptions(exposeHeaders: ['X-Custom'])))
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(res.headers['access-control-expose-headers'], 'X-Custom');
  });

  test('预检后 handler 仍可正常处理（GET 非预检）', () async {
    final app = ElServer()
      ..use(cors())
      ..get('/x', (c) => c.json({'ok': true}));
    final res = await app.request('/x', headers: {'origin': 'https://a.com'});
    expect(res.statusCode, 200);
    expect(jsonDecode(await res.readAsString()), {'ok': true});
  });
}

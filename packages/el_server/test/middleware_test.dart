import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('Bearer 接受异步校验并传递用户，拒绝缺失、错误及重复凭据', () async {
    final tokens = <String>[];
    final user = ElKey<String>('user');
    final app = ElServer()
      ..use(
        bearerAuth(
          verify: (token, c) async {
            tokens.add(token);
            c.write(user, 'Ada');
            return token == 'ok+/==';
          },
        ),
      )
      ..get('/', (c) => c.text(c.read(user)!));
    for (final auth in ['', 'Basic user', 'Bearer ', 'Bearer bad token', 'Bearer bad']) {
      final res = await app.request('/', headers: {'authorization': auth});
      expect(res.statusCode, 401);
      expect(res.headers['www-authenticate'], 'Bearer');
    }
    final req = ElRequest('GET', Uri.parse('/'));
    req.headers
      ..add('authorization', 'Bearer ok+/==')
      ..add('authorization', 'Bearer bad');
    expect((await app.handle(req)).statusCode, 401);
    final res = await app.request('/', headers: {'authorization': 'bEaRer ok+/=='});
    expect(await res.readAsString(), 'Ada');
    expect(tokens, ['bad', 'ok+/==']);
  });

  test('请求 ID 默认重新生成，日志和响应使用同一 ID', () async {
    final logs = <String>[];
    final app = ElServer()
      ..use(requestId())
      ..use(logger())
      ..get('/', (c) => c.text(c.requestId!));
    final res = await runZoned(
      () => app.request('/', headers: {'X-Request-ID': 'client'}),
      zoneSpecification: ZoneSpecification(print: (_, _, _, line) => logs.add(line)),
    );
    final id = res.headers['x-request-id']!;
    expect(id, isNot('client'));
    expect(await res.readAsString(), id);
    expect(logs, hasLength(2));
    expect(logs, everyElement(startsWith('[$id] ')));
    expect((await app.request('/missing')).headers['x-request-id'], isNot(id));
  });

  test('仅信任合法 ID，安全响应头在 400、404 和提前返回时仍生效', () async {
    final app = ElServer()
      ..use(requestId(trustHeader: true))
      ..use(secureHeaders(headers: {'X-Frame-Options': 'DENY'}))
      ..get('/', (c) => c.text(c.queryParam('q')))
      ..get('/private', (c) => c.text('ok'), middleware: [bearerAuth(verify: (_, _) => false)]);
    for (final path in ['/', '/missing', '/private']) {
      final res = await app.request(path, headers: {'x-request-id': 'edge-123'});
      expect(res.headers['x-request-id'], 'edge-123');
      expect(res.headers['x-content-type-options'], 'nosniff');
      expect(res.headers['x-frame-options'], 'DENY');
    }
    final res = await app.request('/', headers: {'x-request-id': 'invalid id'});
    expect(res.headers['x-request-id'], isNot('invalid id'));
  });

  test('安全头不覆盖端点的策略，超时也保留安全头和请求 ID', () async {
    final wait = Completer<void>();
    final app = ElServer(requestTimeout: const Duration(milliseconds: 20))
      ..use(requestId())
      ..use(secureHeaders())
      ..get('/', (c) => c.text('ok', headers: {'x-frame-options': 'DENY'}))
      ..get('/slow', (c) async {
        await wait.future;
        return c.text('late');
      });
    expect((await app.request('/')).headers['x-frame-options'], 'DENY');
    final timeout = await app.request('/slow');
    wait.complete();
    expect(timeout.statusCode, 503);
    expect(timeout.headers['x-frame-options'], 'SAMEORIGIN');
    expect(timeout.headers['x-request-id'], isNotEmpty);
  });

  test('gzip 合并 Vary，保留 Cookie，删除旧长度并弱化强 ETag', () async {
    final app = ElServer()
      ..use(compress(minSize: 1))
      ..get('/', (c) {
        c.header('vary', 'Origin');
        c.cookie(Cookie('a', '1'));
        c.cookie(Cookie('b', '2'));
        return c.text('hello', headers: {'content-length': '5', 'etag': '"abc"'});
      });
    final res = await app.request('/', headers: {'accept-encoding': 'br, GZIP;q=0.5'});
    expect(res.headers['content-encoding'], 'gzip');
    expect(res.headers['content-length'], isNull);
    expect(res.body.contentLength, isNull);
    expect(res.headers['etag'], 'W/"abc"');
    expect(res.headers.getAll('set-cookie'), hasLength(2));
    expect(res.headers['vary'], 'Origin, Accept-Encoding');
    expect(await utf8.decodeStream(res.read().transform(gzip.decoder)), 'hello');
    for (final enc in ['gzip;q=0, *;q=1', 'br', '*;q=0', '', 'gzip;q=0.2, identity;q=1', 'gzip;q=bad']) {
      final plain = await app.request('/', headers: {'accept-encoding': enc});
      expect(plain.headers['vary'], 'Origin, Accept-Encoding');
      expect(plain.headers['content-encoding'], isNull);
      expect(await plain.readAsString(), 'hello');
    }
  });

  test('压缩跳过小包、范围、空响应、已有编码、no-transform、SSE 和二进制', () async {
    final app = ElServer()
      ..use(compress(minSize: 3))
      ..get('/small', (c) => c.text('hi'))
      ..get('/partial', (c) => c.text('test', statusCode: 206))
      ..get('/empty', (c) => c.body(null, statusCode: 204))
      ..get('/br', (c) => c.text('test', headers: {'content-encoding': 'br'}))
      ..get('/private', (c) => c.text('test', headers: {'cache-control': 'private, no-transform'}))
      ..get('/events', (c) => c.text('test', headers: {'content-type': 'text/event-stream'}))
      ..get('/binary', (c) => c.body([1, 2, 3]));
    for (final path in ['small', 'partial', 'empty', 'br', 'private', 'events', 'binary']) {
      final res = await app.request('/$path', headers: {'accept-encoding': 'gzip'});
      expect(res.headers['content-encoding'], path == 'br' ? 'br' : isNull);
    }
  });

  test('真实 HTTP gzip 解压后得到原始分块 JSON', () async {
    final app = ElServer()
      ..use(compress())
      ..get(
        '/',
        (c) => c.stream(
          Stream.fromIterable([utf8.encode('{"x":'), utf8.encode('1}')]),
          headers: {'content-type': 'application/json'},
        ),
      );
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient()..autoUncompress = false;
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      req.headers.set('accept-encoding', 'gzip');
      final res = await req.close();
      expect(res.headers.value('content-encoding'), 'gzip');
      expect(await utf8.decodeStream(res.transform(gzip.decoder)), '{"x":1}');
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

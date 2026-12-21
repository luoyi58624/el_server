import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('CSRF 准确校验来源与端口，缺失时才允许回退到 Referer', () async {
    final app = ElServer()
      ..use(csrf())
      ..get('/', (c) => c.text('ok'))
      ..post('/', (c) => c.text('ok'));
    expect((await app.request('/')).statusCode, 200);
    Future<int> send(Map<String, String> headers) async =>
        (await app.request('https://app.test:8443/', method: 'POST', headers: headers)).statusCode;
    expect(await send({'origin': 'https://app.test:8443'}), 200);
    expect(await send({'referer': 'https://app.test:8443/form?a=1'}), 200);
    for (final origin in [
      'null',
      'https://app.test',
      'http://app.test:8443',
      'https://app.test.evil:8443',
      'https://app.test:8443/path',
      'https://x@app.test:8443',
    ]) {
      expect(await send({'origin': origin, 'referer': 'https://app.test:8443/'}), 403);
    }
    expect(await send({}), 403);
    final external = ElServer()
      ..use(csrf(origins: ['https://ui.test']))
      ..post('/', (c) => c.text('yes'));
    expect((await external.request('/', method: 'POST', headers: {'origin': 'https://ui.test'})).statusCode, 200);
    expect(() => csrf(origins: ['*']), throwsArgumentError);
  });

  test('签名 Cookie 支持中文，绑定名称，拒绝改写、重名、无签名及错误密钥', () async {
    final signer = ElCookieSigner('s' * 32);
    expect(() => ElCookieSigner('short'), throwsArgumentError);
    final cookie = signer.sign('demo', '张三:⭐');
    final app = ElServer()
      ..get('/set', (c) {
        c.cookie(cookie..path = '/');
        return c.text('ok');
      })
      ..get('/', (c) => c.text(signer.read(c.req, 'demo') ?? 'missing'));
    final line = (await app.request('/set')).headers['set-cookie']!.split(';').first;
    Future<String> read(String line) async => (await app.request('/', headers: {'Cookie': line})).readAsString();
    expect(await read(line), '张三:⭐');
    final other = signer.sign('other', '张三:⭐');
    for (final value in [
      'demo=plain',
      '$line; $line',
      'demo=${other.value}',
      'demo=X${cookie.value}',
      '$line!',
      'demo=${ElCookieSigner('x' * 32).sign('demo', 'a').value}',
    ]) {
      expect(await read(value), 'missing');
    }
  });

  test('IP 限制支持 CIDR、IPv6、双栈映射地址和可信代理，拒绝优先', () async {
    final app = ElServer(trustProxy: (ip) => ip.isLoopback)
      ..use(ipRestriction(allow: ['10.0.0.0/9', '2001:db8::/32'], deny: ['10.0.0.3', '2001:db8:7::/48']))
      ..get('/', (c) => c.text('ok'));
    Future<int> send(String ip) async => (await app.request('/', remoteAddress: InternetAddress(ip))).statusCode;
    for (final ip in ['10.0.0.3', '10.128.2.3', '::ffff:10.0.0.3', '2001:db8:7::3']) {
      expect(await send(ip), 403);
    }
    for (final ip in ['10.127.255.255', '::ffff:10.0.1.1', '2001:db8::8']) {
      expect(await send(ip), 200);
    }
    expect((await app.request('/')).statusCode, 403);
    expect(
      (await app.request(
        '/',
        remoteAddress: InternetAddress.loopbackIPv4,
        headers: {'x-forwarded-for': '10.1.1.1'},
      )).statusCode,
      200,
    );
    expect(
      (await app.request(
        '/',
        remoteAddress: InternetAddress('192.0.2.2'),
        headers: {'x-forwarded-for': '10.1.1.1'},
      )).statusCode,
      403,
    );
    expect(() => ipRestriction(allow: ['10.0.0.0/33']), throwsArgumentError);
    expect(() => ipRestriction(deny: ['bad']), throwsArgumentError);
  });

  test('固定窗口按键独立计数，容量有界，过期后重置', () async {
    final app = ElServer()
      ..use(rateLimit(limit: 2, duration: const Duration(milliseconds: 100), maxKeys: 2, key: (c) => c.path))
      ..get('/:id', (c) => c.text('ok'));
    final batch = await Future.wait(List.generate(3, (_) => app.request('/a')));
    expect(batch.map((r) => r.statusCode), [200, 200, 429]);
    expect(batch.first.headers['x-ratelimit-remaining'], '1');
    expect(batch.last.headers['retry-after'], '1');
    expect((await app.request('/b')).statusCode, 200);
    expect((await app.request('/c')).statusCode, 429);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect((await app.request('/c')).statusCode, 200);
    expect(() => rateLimit(limit: 0, duration: const Duration(seconds: 1)), throwsRangeError);
  });

  test('Server-Timing 保留已有指标，错误响应同样计时', () async {
    final app = ElServer()
      ..use(serverTiming())
      ..get('/', (c) => c.text('ok', headers: {'server-timing': 'db;dur=2'}));
    expect((await app.request('/')).headers['server-timing'], startsWith('db;dur=2, app;dur='));
    expect((await app.request('/missing')).headers['server-timing'], startsWith('app;dur='));
    expect(() => serverTiming(name: 'bad name'), throwsArgumentError);
  });

  test('动态 ETag 支持弱比较、列表、* 及 HEAD，保留多值 Cookie，不触碰流式正文', () async {
    final app = ElServer()
      ..use(etag())
      ..get('/', (c) {
        c.cookie(Cookie('a', '1'));
        c.cookie(Cookie('b', '2'));
        return c.json({'v': c.query['v']});
      })
      ..get('/own', (c) => c.text('test', headers: {'etag': '"custom"', 'content-length': '4'}))
      ..get('/stream', (c) => c.stream(Stream.value([1, 2, 3])))
      ..post('/', (c) => c.text('ok'));
    final res = await app.request('/');
    final tag = res.headers['etag']!;
    expect(jsonDecode(await res.readAsString()), {'v': null});
    for (final condition in ['*', tag, '"other", ${tag.substring(2)}']) {
      final cached = await app.request('/', headers: {'if-none-match': condition});
      expect(cached.statusCode, 304);
      expect(cached.headers.getAll('set-cookie'), hasLength(2));
      expect(await cached.readAsString(), '');
    }
    expect((await app.request('/?v=1', headers: {'if-none-match': tag})).statusCode, 200);
    expect((await app.request('/', method: 'HEAD', headers: {'if-none-match': tag})).statusCode, 304);
    expect((await app.request('/', method: 'POST', headers: {'if-none-match': '*'})).statusCode, 200);
    final own = await app.request('/own', headers: {'if-none-match': 'W/"custom"'});
    expect(own.statusCode, 304);
    expect(own.headers['content-length'], isNull);
    final stream = await app.request('/stream');
    expect(stream.headers['etag'], isNull);
    expect(await stream.read().single, [1, 2, 3]);
  });

  test('gzip 与 ETag 并用，协商后的正文保持可读', () async {
    final app = ElServer()
      ..use(compress(minSize: 1))
      ..use(etag())
      ..get('/', (c) => c.text('hello'));
    final res = await app.request('/', headers: {'accept-encoding': 'gzip'});
    expect(await utf8.decodeStream(res.read().transform(gzip.decoder)), 'hello');
    final cached = await app.request('/', headers: {'accept-encoding': 'gzip', 'if-none-match': res.headers['etag']!});
    expect(cached.statusCode, 304);
    expect(cached.headers['content-encoding'], isNull);
    expect(cached.headers['vary'], contains('Accept-Encoding'));
  });
}

import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:el_server/static.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempRoot;

  setUpAll(() async {
    final temp = Directory(p.join(Directory.current.path, '.temp'))..createSync(recursive: true);
    tempRoot = await temp.createTemp('static-');
    File(p.join(tempRoot.path, 'empty.txt')).writeAsStringSync('');
    File(p.join(tempRoot.path, 'hello.txt')).writeAsStringSync('hello');
    File(p.join(tempRoot.path, 'style.css')).writeAsStringSync('body{}');
    File(p.join(tempRoot.path, '.env')).writeAsStringSync('SECRET=1');
    Directory(p.join(tempRoot.path, 'docs')).createSync();
    File(p.join(tempRoot.path, 'docs', 'index.html')).writeAsStringSync('<h1>docs</h1>');
  });

  tearDownAll(() {
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
  });

  test('命中文件：返回内容与 MIME 类型', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final res = await app.request('/hello.txt');
    expect(res.statusCode, 200);
    expect(await res.readAsString(), 'hello');
    expect(res.headers['content-type'], 'text/plain');

    final css = await app.request('/style.css');
    expect(css.headers['content-type'], 'text/css');
  });

  test('未命中文件：交给后续处理（404）', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final res = await app.request('/missing.txt');
    expect(res.statusCode, 404);
  });

  test('URL 前缀挂载：前缀外交给后续处理', () async {
    final app = ElServer()
      ..use(serveStatic(tempRoot.path, path: '/static'))
      ..get('/api/x', (c) => c.json({'ok': true}));

    final hit = await app.request('/static/hello.txt');
    expect(hit.statusCode, 200);

    final api = await app.request('/api/x');
    expect(api.statusCode, 200);

    final miss = await app.request('/hello.txt');
    expect(miss.statusCode, 404);
  });

  test('目录请求：配置 index 时返回索引文件', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path, index: 'index.html'));
    final res = await app.request('/docs/');
    expect(res.statusCode, 200);
    expect(await res.readAsString(), '<h1>docs</h1>');
  });

  test('目录请求无 index：交给后续处理', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final res = await app.request('/docs');
    expect(res.statusCode, 404);
  });

  test('路径穿越被拒绝', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final res = await app.request('/../el_server_static_test/hello.txt');
    expect(res.statusCode, 404);
  });

  test('点文件默认忽略（.env 不返回）', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final res = await app.request('/.env');
    expect(res.statusCode, 404);
  });

  test('点文件 deny 返回 403', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path, dotFiles: DotFiles.deny));
    final res = await app.request('/.env');
    expect(res.statusCode, 403);
  });

  test('点文件 allow 可访问', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path, dotFiles: DotFiles.allow));
    final res = await app.request('/.env');
    expect(res.statusCode, 200);
    expect(await res.readAsString(), 'SECRET=1');
  });

  test('static 未命中文件时放行给后续路由', () async {
    final app = ElServer()
      ..use(serveStatic(tempRoot.path))
      ..get('/api/hello', (c) => c.text('route'));
    final res = await app.request('/api/hello');
    expect(await res.readAsString(), 'route');
  });

  test('ETag 支持列表、弱比较和通配，优先级高于日期', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path, cacheControl: 'public, max-age=60'));
    final first = await app.request('/hello.txt');
    final tag = first.headers['etag']!;
    final date = first.headers['last-modified']!;
    expect(first.headers['cache-control'], 'public, max-age=60');
    for (final headers in [
      {'If-None-Match': tag},
      {'If-None-Match': '"other", ${tag.substring(2)}'},
      {'If-None-Match': '*'},
      {'If-Modified-Since': date},
    ]) {
      final response = await app.request('/hello.txt', headers: headers);
      expect(response.statusCode, 304);
      expect(response.headers['etag'], tag);
      expect(await response.readAsString(), '');
    }
    final changed = await app.request('/hello.txt', headers: {'If-None-Match': '"old"', 'If-Modified-Since': date});
    expect(changed.statusCode, 200);
    expect((await app.request('/hello.txt', headers: {'If-Modified-Since': 'not a date'})).statusCode, 200);
  });

  test('字节范围支持闭区间、开放末尾、后缀和截断', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    for (final (range, body, span) in [
      ('1-3', 'ell', '1-3'),
      ('2-', 'llo', '2-4'),
      ('-2', 'lo', '3-4'),
      ('3-99', 'lo', '3-4'),
      ('-10', 'hello', '0-4'),
    ]) {
      final res = await app.request('/hello.txt', headers: {'range': 'bytes=$range'});
      expect(res.statusCode, 206);
      expect(res.headers['content-range'], 'bytes $span/5');
      expect(res.headers['content-length'], body.length.toString());
      expect(await res.readAsString(), body);
    }
  });

  test('超界或空文件返回 416；无效和多段回退 200', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    for (final (path, range, length) in [('/hello.txt', '5-', 5), ('/hello.txt', '-0', 5), ('/empty.txt', '0-', 0)]) {
      final res = await app.request(path, headers: {'Range': 'bytes=$range'});
      expect(res.statusCode, 416);
      expect(res.headers['Content-Range'], 'bytes */$length');
    }
    for (final value in ['bytes=2-1', 'items=0-1', 'bytes=1-2,3-4', 'bytes=-']) {
      final res = await app.request('/hello.txt', headers: {'range': value});
      expect(res.statusCode, 200);
      expect(await res.readAsString(), 'hello');
    }
  });

  test('If-Range 日期匹配才续传；HEAD 不读文件，POST 交给路由', () async {
    final app = ElServer()
      ..use(serveStatic(tempRoot.path))
      ..post('/hello.txt', (c) => c.text('post'));
    final head = await app.request('/hello.txt', method: 'HEAD', headers: {'range': 'bytes=1-'});
    expect(head.statusCode, 200);
    expect(head.headers['content-length'], '5');
    expect(await head.readAsString(), '');
    for (final (value, code) in [(head.headers['last-modified']!, 206), (head.headers['etag']!, 200), ('"old"', 200)]) {
      final res = await app.request('/hello.txt', headers: {'range': 'bytes=1-', 'if-range': value});
      expect(res.statusCode, code);
    }
    expect(await (await app.request('/hello.txt', method: 'POST')).readAsString(), 'post');
  });

  test('真实 HTTP 下载：响应长度、206、304、HEAD', () async {
    final app = ElServer()..use(serveStatic(tempRoot.path));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    final uri = Uri.parse('http://127.0.0.1:${server.port}/hello.txt');
    try {
      final req = await client.getUrl(uri);
      req.headers.set('range', 'bytes=1-3');
      final res = await req.close();
      expect(res.statusCode, 206);
      expect(res.contentLength, 3);
      expect(await res.expand((chunk) => chunk).toList(), 'ell'.codeUnits);
      final conditional = await client.getUrl(uri);
      conditional.headers.set('if-none-match', res.headers.value('etag')!);
      final cached = await conditional.close();
      expect(cached.statusCode, 304);
      await cached.drain<void>();
      final head = await (await client.headUrl(uri)).close();
      expect(head.contentLength, 5);
      await head.drain<void>();
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

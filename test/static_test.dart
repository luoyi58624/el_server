import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempRoot;

  setUpAll(() async {
    tempRoot = Directory(p.join(Directory.current.path, '.el_server_static_test'));
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    tempRoot.createSync(recursive: true);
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
}

import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('等价路由注册时报错，原路由仍可用', () async {
    final app = ElServer()..get('/users/:id', (c) => c.text(c.param('id')));
    expect(() => app.get('/users/:name/', (c) => c.text('other')), throwsStateError);
    expect(app.routes, hasLength(1));
    app.post('/users/:name', (c) => c.text('created'));
    expect(await (await app.request('/users/123')).readAsString(), '123');
    app.get('/files/*', (c) => c.text('file'));
    expect(() => app.get('/files/*path', (c) => c.text('other')), throwsStateError);
  });

  test('405 只列出匹配方法，隐式 HEAD 不重复，404 仍走自定义处理器', () async {
    final app = ElServer()
      ..use((c, next) {
        c.header('scope', 'yes');
        return next();
      }, path: '/users')
      ..get('/users/:id', (c) => c.text('get'))
      ..head('/users/:id', (c) => c.text('head'))
      ..patch('/users/me', (c) => c.text('patch'))
      ..notFound((c) => c.text('missing', statusCode: 404));
    final res = await app.request('/users/me', method: 'POST');
    expect(res.statusCode, 405);
    expect(res.headers['allow']!.split(', '), unorderedEquals(['GET', 'HEAD', 'PATCH']));
    expect(res.headers['scope'], 'yes');
    final missing = await app.request('/users');
    expect(await missing.readAsString(), 'missing');
    expect(missing.headers, isNot(contains('allow')));
  });

  test('仅 GET 时 405 也允许 HEAD，只有中间件时仍返回 404', () async {
    final app = ElServer()
      ..use((c, next) => next())
      ..get('/a', (c) => c.text('ok'));
    expect((await app.request('/a', method: 'PUT')).headers['allow'], 'GET, HEAD');
    expect((await app.request('/other')).statusCode, 404);
  });

  test('分组支持嵌套，路由中间件按顺序执行，只对匹配方法生效', () async {
    final log = <String>[];
    ElMiddleware mark(String name) => (c, next) async {
      log.add(name);
      final response = await next();
      log.add('/$name');
      return response;
    };
    final middleware = [mark('first'), mark('second')];
    final app = ElServer()
      ..use(mark('global'))
      ..group('/api/', (api) {
        api.use(mark('api'));
        api.group('/users', (users) {
          users.get('/:id', (c) => c.text(c.param('id')));
          users.delete('/:id', (c) => c.text(c.param('id')), middleware: middleware);
        });
      });
    middleware.clear();
    final res = await app.request('/api/users/7', method: 'DELETE');
    expect(await res.readAsString(), '7');
    expect(log, ['global', 'api', 'first', 'second', '/second', '/first', '/api', '/global']);
    log.clear();
    await app.request('/api/users/7');
    expect(log, ['global', 'api', '/api', '/global']);
    log.clear();
    await app.request('/api2/users/7');
    expect(log, ['global', '/global']);
  });

  test('子路由保留端点中间件，命名通配参数可用，HEAD 回退也能提前终止', () async {
    final sub = ElServer()
      ..get('/*file', (c) => c.text('handler'), middleware: [(c, next) => c.text(c.param('file'), statusCode: 403)]);
    final app = ElServer()..route('/assets', sub);
    final res = await app.request('/assets/a/b');
    expect(res.statusCode, 403);
    expect(await res.readAsString(), 'a/b');
    expect((await app.request('/assets/a', method: 'HEAD')).statusCode, 403);
    expect((await app.request('/assets/a', method: 'DELETE')).statusCode, 405);
    expect(app.routes, hasLength(1));
  });

  test('CORS 预检先于 405 处理', () async {
    final app = ElServer()
      ..use(cors())
      ..get('/items', (c) => c.text('ok'));
    final res = await app.request(
      '/items',
      method: 'OPTIONS',
      headers: {'origin': 'https://example.com', 'access-control-request-method': 'GET'},
    );
    expect(res.statusCode, 204);
  });

  test('HTTP 异常默认保留状态、消息、响应头；普通错误不泄露细节', () async {
    final app = ElServer()
      ..get('/x', (c) => throw ElHttpException(429, '稍后再试', headers: const {'retry-after': '60'}))
      ..get('/y', (c) => throw StateError('private'));
    final res = await app.request('/x');
    expect(res.statusCode, 429);
    expect(await res.readAsString(), '稍后再试');
    expect(res.headers['retry-after'], '60');
    final failure = await app.request('/y');
    expect(failure.statusCode, 500);
    expect(await failure.readAsString(), 'Internal Server Error');
    expect(() => ElHttpException(200, 'ok'), throwsRangeError);
  });

  test('自定义 onError 接收中间件异常和原始堆栈', () async {
    final failure = ElHttpException(409, 'conflict');
    final trace = StackTrace.current;
    final app = ElServer()
      ..get('/', (c) => c.text('ok'), middleware: [(c, next) => Error.throwWithStackTrace(failure, trace)])
      ..onError(
        (error, c) => c.json({
          'caught': identical(error, failure) && c.stackTrace.toString() == trace.toString(),
        }, statusCode: 422),
      );
    final res = await app.request('/');
    expect(res.statusCode, 422);
    expect(await res.readAsString(), '{"caught":true}');
  });

  test('真实 HTTP 连接发送多块响应并保留 405 的 Allow 头', () async {
    final app = ElServer()
      ..get('/stream', (c) => c.stream(Stream.fromIterable([utf8.encode('第一块'), utf8.encode('第二块')])));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    final uri = Uri.parse('http://127.0.0.1:${server.port}/stream');
    try {
      final get = await (await client.getUrl(uri)).close();
      expect(await get.transform(utf8.decoder).join(), '第一块第二块');
      final post = await (await client.postUrl(uri)).close();
      expect(post.statusCode, 405);
      expect(post.headers.value('allow'), 'GET, HEAD');
      await post.drain<void>();
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

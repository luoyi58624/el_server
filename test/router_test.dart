import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('挂载后新增嵌套模块、路由与中间件同步到各父级', () async {
    final sub = ElRouter();
    final app = ElServer()
      ..route('/v1', sub)
      ..route('/v2/', sub);
    final other = ElServer()..route('/', sub);
    final users = ElRouter();
    sub.route('/org/:org', users);
    users.get('/:id', (c) => c.text('${c.param('org')}:${c.param('id')}'));
    users.use((c, next) {
      c.header('module', 'users');
      return next();
    });
    for (final prefix in ['/v1', '/v2', '']) {
      final res = await (prefix.isEmpty ? other : app).request('$prefix/org/foo/2');
      expect(await res.readAsString(), 'foo:2');
      expect(res.headers['module'], 'users');
    }
    expect((await app.request('/v2/org/foo/2', method: 'POST')).statusCode, 405);
    expect(app.routes.length, 4);
  });

  test('冲突时所有挂载点保持不变，不残留未完成的路由', () async {
    final app = ElServer()..get('/api/b', (c) => c.text('old'));
    final bad = ElRouter()
      ..get('/*rest', (c) => c.text('oops'))
      ..get('/b', (c) => c.text('other'));
    expect(() => app.route('/api', bad), throwsStateError);
    expect((await app.request('/api/other')).statusCode, 404);
    final sub = ElRouter();
    final second = ElServer()..route('/other', sub);
    app.route('/api', sub);
    expect(() => sub.get('/b', (c) => c.text('new')), throwsStateError);
    expect(sub.routes, isEmpty);
    expect((await second.request('/other/b')).statusCode, 404);
    expect(await (await app.request('/api/b')).readAsString(), 'old');
  });

  test('禁止循环及重复挂载，合法挂载仍工作', () {
    final a = ElRouter();
    final b = ElRouter()..route('/a', a);
    final c = ElRouter()..route('/b', b);
    expect(() => a.route('/', c), throwsStateError);
    expect(() => a.route('/', a), throwsStateError);
    expect(() => b.route('/a/', a), throwsStateError);
    a.get('/', (c) => c.text('ok'));
    expect(c.routes.single.path, '/b/a/');
  });

  test('错误和 404 采用最近的处理器，未配置时回退到父级', () async {
    final sub = ElRouter()..get('/bad', (c) => throw StateError('oops'));
    final api = ElRouter()
      ..route('/child', sub)
      ..onError((e, c) => c.text('parent'));
    final app = ElServer()
      ..route('/api', api)
      ..notFound((c) => c.text('root', statusCode: 404));
    Future<String> body(String path) async => (await app.request(path)).readAsString();
    expect(await body('/api/child/bad'), 'parent');
    expect(await body('/api/child/missing'), 'root');
    sub.onError((e, c) => c.text('child error'));
    sub.notFound((c) => c.text('child missing', statusCode: 404));
    expect(await body('/api/child/bad'), 'child error');
    expect(await body('/api/child/missing'), 'child missing');
    expect(await body('/api/children'), 'root');
  });
}

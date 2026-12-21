import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('显式 HEAD 优先，未匹配才回退到 GET，中间件只执行一次', () async {
    var count = 0;
    final app = ElServer()
      ..use((c, next) {
        count++;
        return next();
      })
      ..get('/ping', (c) => c.text('get'))
      ..head('/ping', (c) => c.body(null, statusCode: 204))
      ..get('/other', (c) => c.text(c.method, statusCode: 202));
    expect((await app.request('/ping', method: 'HEAD')).statusCode, 204);
    expect((await app.request('/other', method: 'HEAD')).statusCode, 202);
    expect(count, 2);
  });

  test('静态路由方法不匹配时回溯到参数，再回溯到通配', () async {
    final app = ElServer()
      ..post('/items/latest', (c) => c.text('post'))
      ..get('/items/:id', (c) => c.text(c.param('id')))
      ..put('/items/*path', (c) => c.text(c.param('path')));
    expect(await (await app.request('/items/latest')).readAsString(), 'latest');
    expect(await (await app.request('/items/latest', method: 'PUT')).readAsString(), 'latest');
  });

  test('根通配匹配任意深度，精确路由优先', () async {
    final app = ElServer()
      ..get('/*', (c) => c.text('fallback'))
      ..get('/', (c) => c.text('home'));
    expect(await (await app.request('/a/b')).readAsString(), 'fallback');
    expect(await (await app.request('/')).readAsString(), 'home');
  });

  test('前缀中间件覆盖 404 与根通配，不影响相似前缀', () async {
    final app = ElServer()
      ..use((c, next) {
        c.header('scope', 'api');
        return next();
      }, path: '/api');
    final missing = await app.request('/api/missing');
    expect(missing.statusCode, 404);
    expect(missing.headers['scope'], 'api');
    app.get('/*', (c) => c.text('fallback'));
    expect((await app.request('/api/nested')).headers['scope'], 'api');
    expect((await app.request('/api2')).headers['scope'], isNull);
  });

  test('中间件可以直接返回 ElResponse', () async {
    final app = ElServer()..use((c, next) => ElResponse.text('done', statusCode: 202));
    expect((await app.request('/')).statusCode, 202);
  });

  test('外层能观察到替换后的响应，并保留上下文响应头', () async {
    ElResponse? observed;
    final app = ElServer()
      ..use((c, next) async {
        c.header('before', '1');
        final response = await next();
        observed = c.response;
        c.header('after', '2');
        return response;
      })
      ..use((c, next) async {
        final original = await next();
        return ElResponse.body(await original.readAsString(), statusCode: 202, headers: const {'new': '3'});
      })
      ..get('/', (c) => c.text('original'));
    final result = await app.request('/');
    expect(result, same(observed));
    expect(result.statusCode, 202);
    expect(result.headers, {'before': '1', 'after': '2', 'new': '3'});
    expect(await result.readAsString(), 'original');
  });

  test('子应用的全局中间件与命名通配路由互不干扰', () async {
    final api = ElServer()
      ..use((c, next) {
        c.header('api', 'yes');
        return next();
      })
      ..get('/*path', (c) => c.text(c.param('path')));
    final app = ElServer()..route('/api', api);
    final res = await app.request('/api/a/b');
    expect(await res.readAsString(), 'a/b');
    expect(res.headers['api'], 'yes');
    expect((await app.request('/other')).headers['api'], isNull);
  });

  test('参数分支回溯后清理捕获值，通配支持空后缀', () async {
    final app = ElServer()
      ..get('/users/:id/profile', (c) => c.text('profile'))
      ..get('/users/*rest', (c) => c.text(c.param('rest')));
    expect(await (await app.request('/users/1/other')).readAsString(), '1/other');
    expect(await (await app.request('/users')).readAsString(), '');
  });

  test('错误处理器自身抛错只处理一次，外层仍然收到 500', () async {
    var calls = 0;
    final app = ElServer()
      ..use((c, next) async {
        final response = await next();
        response.headers['after'] = 'done';
        return response;
      })
      ..get('/', (c) => throw StateError('handler'))
      ..onError((error, c) {
        calls++;
        throw StateError('error handler');
      });
    final res = await app.request('/');
    expect(calls, 1);
    expect(res.statusCode, 500);
    expect(res.headers['after'], 'done');
  });
}

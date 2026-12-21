import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  group('路由', () {
    test('GET 返回文本', () async {
      final app = ElServer()..get('/hello', (c) => c.text('Hello'));
      final res = await app.handle(ElRequest('GET', Uri.parse('http://localhost/hello')));
      expect(res.statusCode, 200);
      expect(await res.readAsString(), 'Hello');
    });

    test('JSON 响应', () async {
      final app = ElServer()..get('/api', (c) => c.json({'ok': true}));
      final res = await app.request('/api');
      expect(res.headers['content-type'], 'application/json');
      expect(jsonDecode(await res.readAsString()), {'ok': true});
    });

    test('路径参数', () async {
      final app = ElServer()..get('/users/:id', (c) => c.json({'id': c.param('id')}));
      final res = await app.request('/users/123');
      expect(jsonDecode(await res.readAsString()), {'id': '123'});
    });

    test('静态段优先于参数段', () async {
      final app = ElServer()
        ..get('/users/me', (c) => c.text('me'))
        ..get('/users/:id', (c) => c.text(c.param('id')));
      expect(await (await app.request('/users/me')).readAsString(), 'me');
      expect(await (await app.request('/users/abc')).readAsString(), 'abc');
    });

    test('同位置不同参数名互不干扰', () async {
      final app = ElServer()
        ..get('/u/:a', (c) => c.text('a=${c.param('a')}'))
        ..get('/u/:b/c', (c) => c.text('b=${c.param('b')}'));
      expect(await (await app.request('/u/1')).readAsString(), 'a=1');
      expect(await (await app.request('/u/1/c')).readAsString(), 'b=1');
    });

    test('通配符匹配任意剩余路径', () async {
      final app = ElServer()..get('/files/*', (c) => c.text('file'));
      final res = await app.request('/files/a/b/c.txt');
      expect(res.statusCode, 200);
    });

    test('命名通配捕获剩余路径', () async {
      final app = ElServer()..get('/static/*filepath', (c) => c.text(c.param('filepath')));
      expect(await (await app.request('/static/a/b.png')).readAsString(), 'a/b.png');
    });

    test('查询参数', () async {
      final app = ElServer()
        ..get('/search', (c) => c.text('${c.queryParam('q', 'default')}:${c.queryParam('page', '1')}'));
      expect(await (await app.request('/search?q=dart&page=2')).readAsString(), 'dart:2');
      expect(await (await app.request('/search')).readAsString(), 'default:1');
    });

    test('POST 解析 JSON body', () async {
      final app = ElServer()..post('/users', (c) async => c.json(await c.req.json()));
      final res = await app.request('/users', method: 'POST', body: '{"name":"a"}');
      expect(jsonDecode(await res.readAsString()), {'name': 'a'});
    });

    test('未匹配路由返回 404', () async {
      final app = ElServer()..get('/hello', (c) => c.text('Hello'));
      final res = await app.request('/nope');
      expect(res.statusCode, 404);
    });

    test('HEAD 请求降级为 GET', () async {
      final app = ElServer()..get('/ping', (c) => c.text('pong'));
      final res = await app.handle(ElRequest('HEAD', Uri.parse('http://localhost/ping')));
      expect(res.statusCode, 200);
    });

    test('重定向', () async {
      final app = ElServer()..get('/old', (c) => c.redirect('/new'));
      final res = await app.request('/old');
      expect(res.statusCode, 302);
      expect(res.headers['location'], '/new');
    });

    test('HTML 响应', () async {
      final app = ElServer()..get('/page', (c) => c.html('<h1>Hi</h1>'));
      final res = await app.request('/page');
      expect(res.headers['content-type'], startsWith('text/html'));
    });
  });

  group('中间件', () {
    test('洋葱模型：before 顺序执行，after 逆序执行', () async {
      final log = <String>[];
      final app = ElServer()
        ..use((c, next) async {
          log.add('a1');
          final response = await next();
          log.add('a2');
          return response;
        })
        ..use((c, next) async {
          log.add('b1');
          final response = await next();
          log.add('b2');
          return response;
        })
        ..get('/x', (c) async {
          log.add('h');
          return c.text('ok');
        });
      await app.request('/x');
      expect(log, ['a1', 'b1', 'h', 'b2', 'a2']);
    });

    test('路径作用域中间件只作用于子路径', () async {
      final log = <String>[];
      final app = ElServer()
        ..use((c, next) async {
          log.add('api');
          return next();
        }, path: '/api')
        ..get('/api/users', (c) => c.text('users'))
        ..get('/other', (c) => c.text('other'));
      await app.request('/api/users');
      await app.request('/other');
      expect(log, ['api']);
    });

    test('中间件可提前终止', () async {
      var reached = false;
      final app = ElServer()
        ..use((c, next) => c.text('blocked'))
        ..get('/x', (c) async {
          reached = true;
          return c.text('ok');
        });
      final res = await app.request('/x');
      expect(await res.readAsString(), 'blocked');
      expect(reached, isFalse);
    });

    test('中间件间通过 write/read 传递数据', () async {
      final user = ElKey<String>('user');
      final app = ElServer()
        ..use((c, next) async {
          c.write(user, 'alice');
          return next();
        })
        ..get('/profile', (c) => c.json({'user': c.read(user)}));
      final res = await app.request('/profile');
      expect(jsonDecode(await res.readAsString()), {'user': 'alice'});
    });

    test('after 阶段可追加响应头', () async {
      final app = ElServer()
        ..use((c, next) async {
          final response = await next();
          c.header('X-After', 'done');
          return response;
        })
        ..get('/x', (c) => c.text('ok'));
      final res = await app.request('/x');
      expect(res.headers['X-After'], 'done');
    });

    test('next 被多次调用抛错并由错误处理接管', () async {
      final app = ElServer()
        ..use((c, next) async {
          await next();
          return next();
        })
        ..get('/x', (c) => c.text('ok'));
      final res = await app.request('/x');
      expect(res.statusCode, 500);
    });
  });

  group('错误处理', () {
    test('自定义 notFound', () async {
      final app = ElServer()
        ..notFound((c) => c.json({'error': 'not found'}, statusCode: 404))
        ..get('/x', (c) => c.text('ok'));
      final res = await app.request('/nope');
      expect(res.statusCode, 404);
      expect(jsonDecode(await res.readAsString()), {'error': 'not found'});
    });

    test('handler 抛错默认 500', () async {
      final app = ElServer()..get('/boom', (c) => throw StateError('boom'));
      final res = await app.request('/boom');
      expect(res.statusCode, 500);
    });

    test('自定义 onError', () async {
      final app = ElServer()
        ..onError((error, c) => c.json({'error': '$error'}, statusCode: 500))
        ..get('/boom', (c) => throw StateError('boom'));
      final res = await app.request('/boom');
      expect(res.statusCode, 500);
      expect(jsonDecode(await res.readAsString()), {'error': 'Bad state: boom'});
    });

    test('onError 后外层中间件 after 阶段仍执行', () async {
      final log = <String>[];
      final app = ElServer()
        ..use((c, next) async {
          log.add('before');
          final response = await next();
          log.add('after');
          return response;
        })
        ..get('/boom', (c) => throw StateError('boom'));
      final res = await app.request('/boom');
      expect(res.statusCode, 500);
      expect(log, ['before', 'after']);
    });
  });

  group('组合', () {
    test('route 挂载子应用', () async {
      final api = ElServer()..get('/users', (c) => c.json({'users': []}));
      final app = ElServer()..route('/api/v1', api);
      final res = await app.request('/api/v1/users');
      expect(res.statusCode, 200);
      expect(await app.request('/api/v1/nope').then((r) => r.statusCode), 404);
    });

    test('route 挂载后子应用中件件一并生效', () async {
      final x = ElKey<int>();
      final api = ElServer()
        ..use((c, next) async {
          c.write(x, 1);
          return next();
        })
        ..get('/u', (c) => c.json({'x': c.read(x)}));
      final app = ElServer()..route('/api', api);
      final res = await app.request('/api/u');
      expect(jsonDecode(await res.readAsString()), {'x': 1});
    });

    test('全局中间件 + 子应用', () async {
      final log = <String>[];
      final api = ElServer()..get('/u', (c) => c.text('u'));
      final app = ElServer()
        ..use((c, next) async {
          log.add('global');
          return next();
        })
        ..route('/api', api);
      await app.request('/api/u');
      expect(log, ['global']);
    });
  });

  group('serve 集成', () {
    test('真实端口 HTTP 请求', () async {
      final app = ElServer()
        ..get('/ping', (c) => c.json({'pong': true}))
        ..post('/echo', (c) async => c.json(await c.req.json()));
      final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
      final client = HttpClient();
      try {
        final res = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/ping')).then((req) => req.close());
        expect(res.statusCode, 200);
        expect(jsonDecode(await res.transform(utf8.decoder).join()), {'pong': true});

        final postRes = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/echo')).then((req) {
          req.headers.contentType = ContentType.json;
          req.write('{"name":"a"}');
          return req.close();
        });
        expect(jsonDecode(await postRes.transform(utf8.decoder).join()), {'name': 'a'});
      } finally {
        client.close();
        await server.close();
      }
    });

    test('serve 集成 404', () async {
      final app = ElServer()..get('/ping', (c) => c.text('pong'));
      final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
      final client = HttpClient();
      try {
        final res = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/nope')).then((req) => req.close());
        expect(res.statusCode, 404);
      } finally {
        client.close();
        await server.close();
      }
    });
  });
}

import 'dart:async';
import 'dart:io';

import 'package:el_openapi/el_openapi.dart';
import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:el_server/static.dart';
import 'package:el_storage/el_storage.dart';
import 'package:el_validator/el_validator.dart';

import 'hello.dart' show hello;

/// 首页展示相邻 demo 标记间的处理器，允许片段内有空行。
abstract final class Demos {
  static void register(ElServer app, ElStorage store, String jwtSecret) {
    app.get('/hello', hello);

    // demo: path
    app.get('/demo/users/:id', (c) {
      final id = c.param('id').toIntOrNull();
      if (id == null || id <= 0) {
        throw ElHttpException(400, '请输入正整数 ID');
      }
      const users = {7: 'Ada', 42: 'Lin'};
      if (!users.containsKey(id)) {
        throw ElHttpException(404, '用户不存在');
      }
      return c.json({'id': id, 'name': users[id]});
    });

    // demo: query
    app.get('/demo/search', (c) {
      final q = c.query['q'] ?? '';
      final page = c.query['page'].toIntOrNull() ?? 1;
      if (page < 1) throw ElHttpException(400, '页码从 1 开始');
      return c.json({'keyword': q, 'page': page});
    });

    // demo: router
    final api = ElRouter();
    app.route('/demo/v1', api);
    api.group('/books', (books) {
      books.get('/:isbn', (c) => c.json({'isbn': c.param('isbn'), 'path': c.path}));
    });

    // demo: json
    app.post('/demo/orders', (c) async {
      final data = await c.req.json();
      final count = data['count'].toIntOrNull();
      final paid = data['paid'].toBoolOrNull();
      if (count == null || count < 1 || paid == null) {
        throw ElHttpException(400, '请检查 count 和 paid');
      }
      return c.json({'count': count, 'paid': paid}, statusCode: 201);
    });

    // demo: form
    app.post('/demo/form', (c) async {
      final form = await c.req.formData();
      final name = form['name']?.trim() ?? '';
      if (name.isEmpty) throw ElHttpException(400, '请填写姓名');
      return c.json({'name': name, 'city': form['city']});
    });

    // demo: upload
    app.post('/demo/upload', (c) async {
      final form = await c.req.multipart(maxFileSize: 1 << 20);
      final file = form.file('file');
      if (file == null) throw ElHttpException(400, '缺少文件');
      return c.json({'filename': file.filename, 'bytes': file.size, 'type': file.contentType});
    });

    // demo: middleware
    final visitor = ElKey<String>('visitor');
    app.use((c, next) async {
      c.write(visitor, c.query['name'] ?? 'Guest');
      final response = await next();
      response.headers['x-demo'] = 'after-handler';
      return response;
    }, path: '/demo/greet');
    app.get('/demo/greet', (c) {
      final name = c.read(visitor);
      return c.text('Hello, $name!');
    });

    // demo: context
    final language = ElKey<String>('language');
    Future<String> greeting() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return ElContext.current.read(language) == 'zh' ? '你好' : 'Hello';
    }

    app.use(contextStorage(), path: '/demo/context');
    app.get('/demo/context', (c) async {
      c.write(language, c.queryParam('lang', 'zh'));
      return c.json({'message': await greeting(), 'sameRequest': identical(c, ElContext.current)});
    });

    // demo: resources
    final visits = ElKey<Map<String, int>>('visits');
    app.onStart((resources) {
      resources.provide(visits, {'count': 0}, dispose: (counts) => counts.clear());
    });
    app.get('/demo/resources', (c) {
      final counts = c.resources.read(visits);
      final count = counts.update('count', (n) => n + 1);
      return c.json({'visits': count});
    });

    // demo: lifecycle
    app.get('/demo/lifecycle', (c) async {
      final events = <String>[];
      final sandbox = ElServer();
      sandbox.onClose(() => events.add('应用清理完成'));
      sandbox.onStart((resources) {
        events.add('启动插件');
        resources.onClose(() => events.add('插件已卸载'));
        final timer = Stopwatch()..start();
        resources.provide(
          ElKey<Stopwatch>(),
          timer,
          dispose: (watch) {
            watch.stop();
            events.add('计时器已停止');
          },
        );
        if (c.query['mode'] == '模拟失败') throw StateError('启动失败');
      });
      try {
        await sandbox.start();
        events.add('启动成功，准备关闭');
      } on StateError catch (error) {
        events.add('回滚后收到：${error.message}');
      } finally {
        await sandbox.close();
      }
      return c.json({'events': events});
    });

    // demo: headers
    app.get('/demo/headers', (c) {
      final tag = c.headers['x-tag'] ?? 'untagged';
      c.header('x-reply', tag);
      return c.json({'tag': tag});
    });

    // demo: cookies
    app.get('/demo/cookie', (c) {
      final visits = c.req.cookies.where((cookie) => cookie.name == 'visits').firstOrNull?.value.toIntOrNull() ?? 0;
      c.cookie(
        Cookie('visits', '${visits + 1}')
          ..path = '/demo/cookie'
          ..httpOnly = true,
      );
      return c.json({'visits': visits + 1});
    });

    // demo: jwt
    app.get('/demo/me', (c) {
      final payload = c.jwtPayload;
      return c.json({'user': payload?['username']});
    }, middleware: [jwt(JwtOptions(secret: jwtSecret))]);

    // demo: errors
    app.group('/demo/check', (router) {
      router.onError((e, c) {
        if (e is! ElHttpException) throw e;
        return c.json({'reason': e.message}, statusCode: e.statusCode);
      });
      router.get('/', (c) {
        if (c.query['code'] != 'dart') {
          throw ElHttpException(422, '邀请码不正确');
        }
        return c.text('OK');
      });
    });

    // demo: range
    app.use(serveStatic('public', path: '/demo/files'));

    // demo: stream
    app.get('/demo/stream', (c) {
      final events = Stream.periodic(
        const Duration(milliseconds: 400),
        (i) => ElSseEvent(id: '$i', data: 'event ${i + 1}'),
      ).take(4);
      return c.sse(events);
    });

    // demo: storage
    app.post('/demo/note', (c) async {
      final data = await c.req.json();
      final text = data['text'];
      if (text is! String || text.length > 120) {
        throw ElHttpException(400, '请输入 120 字以内的内容');
      }
      final previous = store.getItem<String>('note');
      store.setItem('note', text);
      return c.json({'previous': previous, 'saved': text});
    });

    // demo: csrf
    app.post('/demo/csrf', (c) {
      return c.json({'origin': c.headers['origin'], 'accepted': true});
    }, middleware: [csrf()]);

    // demo: signed
    // 仅供本机演示。正式环境从密钥管理服务或环境变量加载随机密钥。
    final signer = ElCookieSigner('local-only-cookie-example-not-a-secret');
    app.get('/demo/signed', (c) {
      final previous = signer.read(c.req, 'signedVisits');
      final visits = (int.tryParse(previous ?? '') ?? 0) + 1;
      c.cookie(
        signer.sign('signedVisits', '$visits')
          ..path = '/demo/signed'
          ..httpOnly = true
          ..sameSite = SameSite.lax,
      );
      return c.json({'verified': previous != null, 'visits': visits});
    });

    // demo: etag
    app.get('/demo/etag', (c) {
      return c.json({'version': c.queryParam('v', '1')});
    }, middleware: [etag()]);

    // demo: ip
    app.get(
      '/demo/ip',
      (c) => c.json({'client': c.req.ip}),
      middleware: [
        ipRestriction(allow: ['127.0.0.0/8', '::1']),
      ],
    );

    // demo: limit
    app.get(
      '/demo/limit',
      (c) => c.text('OK'),
      middleware: [rateLimit(limit: 3, duration: const Duration(seconds: 10))],
    );

    // demo: timing
    app.get('/demo/timing', (c) async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return c.text('OK');
    }, middleware: [serverTiming()]);

    // demo: uploadStream
    app.post('/demo/upload-stream', (c) async {
      final results = <Map<String, Object>>[];
      await for (final part in c.req.multipartStream(maxFileSize: 1 << 20)) {
        if (part.filename == null) continue;
        var chunks = 0;
        var size = 0;
        await for (final chunk in part.read()) {
          chunks++;
          size += chunk.length;
        }
        results.add({'name': part.filename!, 'chunks': chunks, 'bytes': size});
      }
      return c.json(results);
    });

    // demo: policy
    app.post('/demo/policy', (c) async {
      return c.text(await c.req.text());
    }, options: const ElRouteOptions(maxBodySize: 12));

    // demo: cancellation
    app.get('/demo/cancellation', (c) async {
      final completed = Completer<bool>();
      final delay = c.query['mode'] == '超时' ? 800 : 20;
      final work = Timer(Duration(milliseconds: delay), () => completed.complete(true));
      final ok = await Future.any([completed.future, c.cancelled.then((_) => false)]);
      work.cancel();
      return c.text(ok ? '处理完成' : '任务已取消');
    }, options: const ElRouteOptions(requestTimeout: Duration(milliseconds: 200)));

    // demo: validateJson
    final member = v.object({
      'name': v.string().trim().min(2).max(20),
      'age': v.int().min(18).optional(),
      'emails': v.list(v.string().email()).min(1).max(3),
    }, strict: true);
    app.post('/demo/validate/member', (c) async {
      final data = await c.validateJson(member);
      return c.json(data);
    });

    // demo: validateQuery
    final profile = v.object({'id': v.int().min(1)}).map((data) => data['id'] as int);
    final paging = v
        .object({'page': v.int().min(1), 'size': v.int().min(1).max(50)})
        .map((data) => (page: data['page'] as int, size: data['size'] as int));
    app.get('/demo/validate/users/:id', (c) {
      final id = c.validateParams(profile);
      final p = c.validateQuery(paging);
      return c.json({'id': id, 'offset': (p.page - 1) * p.size, 'limit': p.size});
    });

    // demo: validateForm
    final client = v.object({
      'x-client': v.string().oneOf(['web', 'app']),
    });
    final preferences = v.object({'nickname': v.string().trim().min(2), 'notify': v.bool()});
    app.post('/demo/validate/preferences', (c) async {
      final meta = c.validateHeaders(client);
      final data = await c.validateForm(preferences);
      return c.json({...meta, ...data});
    });

    // demo: openApi
    final productId = v.object({'id': v.int().min(1)}).map((row) => row['id'] as int);
    app.get(
      '/demo/catalog/:id',
      ElOpenApi.operation(
        summary: '查询商品',
        description: '输入商品 ID，设置 `detail=true` 时一并返回价格。',
        tags: ['商品'],
        params: productId,
        query: v.object({'detail': v.bool().optional()}),
        responses: {
          200: ElApiResponse(
            '商品信息',
            schema: v.object({'id': v.int(), 'name': v.string(), 'price': v.number().optional()}),
            example: {'id': 42, 'name': '咖啡', 'price': 18},
          ),
        },
        handler: (c, input) =>
            c.json({'id': input.params, 'name': '咖啡', if (input.query['detail'] == true) 'price': 18}),
      ),
    );
    final docs = ElOpenApi(
      title: '商品 API',
      version: '1.0.0',
      description: '点击接口旁的 **Test** 即可在线调试。示例数据不会写入数据库。',
      include: (route) => route.path == '/demo/catalog' || route.path.startsWith('/demo/catalog/'),
    );
    docs.mount(app); // GET /openapi.json 和 /docs

    // demo: openApiBody
    final product = v.object({'name': v.string().trim().min(2), 'price': v.number().min(0)}, strict: true);
    app.post(
      '/demo/catalog',
      ElOpenApi.operation(
        summary: '预览商品',
        description: '校验并返回商品，不保存到数据库。',
        tags: ['商品'],
        json: product,
        responses: {
          200: ElApiResponse('预览成功', schema: product, example: {'name': '拿铁', 'price': 24}),
        },
        handler: (c, input) => c.json(input.body),
      ),
    );

    // demo: end
    // 只读取指定文件中的示例片段，不对外开放源码目录或任意文件路径。
    final snippets = _snippets();
    app.get('/demo/examples', (c) => c.json(snippets));
  }

  static Map<String, String> _snippets() {
    final source = File.fromUri(Platform.script.resolve('demos.dart')).readAsLinesSync();
    final snippets = <String, String>{
      'hello': File.fromUri(Platform.script.resolve('hello.dart')).readAsStringSync().trimRight(),
    };
    const marker = '    // demo: ';
    String? key;
    final lines = <String>[];
    for (final line in source) {
      if (line.startsWith(marker)) {
        if (key != null) snippets[key] = lines.join('\n').trimRight();
        key = line.substring(marker.length);
        if (key == 'end') break;
        lines.clear();
      } else if (key != null) {
        lines.add(line.isEmpty ? '' : line.substring(4));
      }
    }
    return snippets;
  }
}

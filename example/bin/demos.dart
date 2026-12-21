import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:el_storage/el_storage.dart';

import 'hello.dart' show hello;

/// 首页直接展示这里注册的处理器。标记到下一个空行之间为可复制的片段。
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
    app.use((c, next) async {
      c.set('visitor', c.query['name'] ?? 'Guest');
      final response = await next();
      response.headers['x-demo'] = 'after-handler';
      return response;
    }, path: '/demo/greet');
    app.get('/demo/greet', (c) {
      final name = c.get<String>('visitor');
      return c.text('Hello, $name!');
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
      final payload = c.get<Map<String, dynamic>>('jwtPayload');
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
      final lines = Stream.periodic(
        const Duration(milliseconds: 400),
        (i) => utf8.encode('data: event ${i + 1}\n\n'),
      ).take(4);
      return c.stream(lines, headers: {'content-type': 'text/event-stream; charset=utf-8'});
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
    for (var i = 0; i < source.length; i++) {
      if (!source[i].startsWith(marker)) continue;
      final key = source[i].substring(marker.length);
      final start = ++i;
      while (i < source.length && source[i].trim().isNotEmpty) {
        i++;
      }
      snippets[key] = source.sublist(start, i).map((line) => line.substring(4)).join('\n');
    }
    return snippets;
  }
}

import 'dart:async';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('同名键不冲突，泛型协变也不能写入错误类型', () {
    final first = ElKey<int>('user');
    final other = ElKey<String>('user');
    final c = ElContext(ElRequest('GET', Uri.parse('/')));
    c.write(first, 42);
    expect(c.read(other), isNull);
    c.write(other, 'Ada');
    final ElKey<Object> widened = first;
    expect(() => c.write(widened, 'bad'), throwsA(isA<TypeError>()));
    expect(c.read(first), 42);
    expect(c.read(other), 'Ada');
  });

  test('Zone 按路径启用，跨 await 读取且不会残留到下一次请求', () async {
    final app = ElServer()
      ..use(contextStorage(), path: '/a')
      ..get('/a', (c) async {
        await Future<void>.delayed(Duration.zero);
        return ElContext.current.text('ok');
      })
      ..get('/b', (c) => c.json(ElContext.maybeCurrent == null));
    expect(await (await app.request('/a')).readAsString(), 'ok');
    expect(await (await app.request('/b')).readAsString(), 'true');
    expect(() => ElContext.current, throwsStateError);
  });

  test('并发请求保持独立，嵌套请求退出后恢复外层 Zone', () async {
    final key = ElKey<String>();
    final both = Completer<void>();
    var entered = 0;
    final app = ElServer()..use(contextStorage());
    app.get('/inner', (c) => c.json(ElContext.current.read(key)));
    app.get('/:name', (c) async {
      c.write(key, c.param('name'));
      if (++entered == 2) both.complete();
      await both.future;
      final nested = await app.request('/inner');
      return c.text('${ElContext.current.read(key)}:${await nested.readAsString()}');
    });
    final results = await Future.wait(['a', 'b'].map((name) async => (await app.request('/$name')).readAsString()));
    expect(results, ['a:null', 'b:null']);
  });

  test('错误处理器仍可读取上下文，脱离请求的后台任务不能读取', () async {
    final gate = Completer<void>();
    late Future<ElContext?> lateRead;
    final app = ElServer()
      ..use(contextStorage())
      ..onError((_, c) => ElContext.current.text(c.path, statusCode: 400))
      ..get('/err', (c) {
        lateRead = gate.future.then((_) => ElContext.maybeCurrent);
        throw StateError('failed');
      });
    final response = await app.request('/err');
    expect(response.statusCode, 400);
    expect(await response.readAsString(), '/err');
    gate.complete();
    expect(await lateRead, isNull);
  });

  test('超时立即使仍在运行的 Zone 失效', () async {
    final gate = Completer<void>();
    final checked = Completer<ElContext?>();
    final app = ElServer(requestTimeout: const Duration(milliseconds: 15))
      ..use(contextStorage())
      ..get('/', (c) async {
        await gate.future;
        checked.complete(ElContext.maybeCurrent);
        return c.text('late');
      });
    expect((await app.request('/')).statusCode, 503);
    gate.complete();
    expect(await checked.future, isNull);
  });
}

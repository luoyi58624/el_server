import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('首次无端口请求已开始初始化时，正常关闭不会拒绝这次请求', () async {
    final app = ElServer()..get('/', (c) => c.text('ok'));
    final first = app.request('/');
    final closing = app.close();
    expect(await (await first).readAsString(), 'ok');
    await closing;
  });

  test('并发首次请求只启动一次，应用资源可以跨请求共享，关闭后可重新启动', () async {
    final key = ElKey<List<String>>('visits');
    var starts = 0;
    var closes = 0;
    final app = ElServer()
      ..onStart((r) async {
        starts++;
        await Future<void>.delayed(Duration.zero);
        r.provide(
          key,
          <String>[],
          dispose: (list) {
            closes++;
            list.clear();
          },
        );
      })
      ..get('/:name', (c) {
        final list = c.resources.read(key)..add(c.param('name'));
        return c.json(list.length);
      });
    final results = await Future.wait([app.request('/a'), app.request('/b')]);
    expect(await Future.wait(results.map((res) => res.readAsString())), ['1', '2']);
    expect(starts, 1);
    expect(() => app.onStart((_) {}), throwsStateError);
    await Future.wait([app.close(), app.close()]);
    expect(closes, 1);
    expect(await (await app.request('/a')).readAsString(), '1');
    expect(starts, 2);
    await app.close();
    expect(closes, 2);
  });

  test('仅启动期可注册资源；正常关闭执行全部异步清理并逆序释放', () async {
    final key = ElKey<int>();
    final events = <String>[];
    late ElResources scope;
    final app = ElServer()
      ..onClose(() => events.add('app'))
      ..onStart((r) {
        scope = r;
        events.add('init');
        r.provide(
          key,
          7,
          dispose: (i) async {
            await Future<void>.delayed(Duration.zero);
            events.add('dispose $i');
          },
        );
      })
      ..onStart((r) {
        events.add('read ${r.read(key)}');
        r.onClose(() => events.add('unload'));
      });
    await app.start();
    expect(() => scope.provide(ElKey<int>(), 0), throwsStateError);
    expect(() => scope.onClose(() {}), throwsStateError);
    await app.close();
    expect(() => scope.read(key), throwsStateError);
    expect(events, ['init', 'read 7', 'unload', 'dispose 7', 'app']);
  });

  test('重复资源导致启动失败，回滚已注册资源且允许重试', () async {
    var attempts = 0;
    final released = <int>[];
    final key = ElKey<int>();
    final app = ElServer()
      ..onStart((r) {
        r.provide(key, ++attempts, dispose: released.add);
        if (attempts == 1) r.provide(key, 99);
      });
    await expectLater(app.start(), throwsStateError);
    expect(released, [1]);
    await app.start();
    await app.close();
    expect(released, [1, 2]);
  });

  test('单个清理失败不跳过其他任务，仍向调用者报告异常', () async {
    var count = 0;
    final app = ElServer()
      ..onClose(() {
        count++;
      })
      ..onClose(() => throw StateError('failed'));
    await app.start();
    await expectLater(app.close(), throwsStateError);
    await app.close();
    expect(count, 1);
  });

  test('启动期间关闭应用会等监听完成，再关闭并清理一次', () async {
    final entered = Completer<void>();
    final ready = Completer<void>();
    var closed = 0;
    final app = ElServer()
      ..onStart((r) async {
        entered.complete();
        await ready.future;
      })
      ..onClose(() {
        closed++;
      });
    final listening = app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    await entered.future;
    final closing = app.close();
    ready.complete();
    final server = await listening;
    await closing;
    expect(closed, 1);
    expect(() => app.resources, throwsStateError);
    await server.close();
    expect(closed, 1);
  });

  test('强制关闭后旧请求不会阻止下一轮关闭', () async {
    final gate = Completer<void>();
    final entered = Completer<void>();
    final app = ElServer()
      ..get('/', (c) async {
        entered.complete();
        await gate.future;
        return c.text('done');
      });
    final pending = app.request('/');
    await entered.future;
    final closing = app.close();
    await app.close(force: true);
    await closing;
    await app.start();
    await app.close();
    gate.complete();
    expect((await pending).statusCode, 200);
  });

  test('真实 HTTP 监听器共享同一轮资源，最后一个监听器结束才释放', () async {
    final key = ElKey<String>();
    var started = 0;
    var closed = 0;
    final app = ElServer()
      ..onStart((r) => r.provide(key, 'run ${++started}'))
      ..onClose(() {
        closed++;
      })
      ..get('/', (c) => c.text(c.resources.read(key)));
    final client = HttpClient();
    try {
      final a = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
      final b = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
      await a.close();
      expect(closed, 0);
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${b.port}/'));
      expect(await utf8.decodeStream(await req.close()), 'run 1');
      await Future.wait([b.close(), b.close(), app.close()]);
      expect(closed, 1);
    } finally {
      client.close(force: true);
      await app.close(force: true);
    }
  });

  test('无端口请求处理期间正常关闭需等待处理器结束', () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final key = ElKey<String>();
    var disposed = false;
    final app = ElServer()
      ..onStart(
        (r) => r.provide(
          key,
          'alive',
          dispose: (_) {
            disposed = true;
          },
        ),
      )
      ..get('/', (c) async {
        entered.complete();
        await gate.future;
        return c.text(c.resources.read(key));
      });
    final request = app.request('/');
    await entered.future;
    final closing = app.close();
    await Future<void>.delayed(Duration.zero);
    final early = disposed;
    gate.complete();
    await closing;
    expect(early, isFalse);
    expect(await (await request).readAsString(), 'alive');
    expect(disposed, isTrue);
  });
}

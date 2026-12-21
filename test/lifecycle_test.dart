import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('超时默认值、关闭配置及非法值', () async {
    final app = ElServer();
    expect(app.requestTimeout, const Duration(seconds: 30));
    expect(app.idleTimeout, const Duration(seconds: 15));
    expect(() => ElServer(requestTimeout: Duration.zero), throwsArgumentError);
    expect(() => ElServer(idleTimeout: const Duration(seconds: -1)), throwsArgumentError);
    final unlimited = ElServer(requestTimeout: null, idleTimeout: null)..get('/', (c) => c.text('ok'));
    expect(unlimited.requestTimeout, isNull);
    expect((await unlimited.request('/')).statusCode, 200);
  });

  test('超时后迟到的 next 不再执行业务，也不能覆盖已返回的响应', () async {
    final wait = Completer<void>();
    final finished = Completer<void>();
    var calls = 0;
    late ElContext context;
    final app = ElServer(requestTimeout: const Duration(milliseconds: 15))
      ..use((c, next) async {
        context = c;
        await wait.future;
        c.header('late', 'yes');
        await next();
        finished.complete();
        return c.text('late');
      })
      ..get('/', (c) {
        calls++;
        return c.text('ok');
      });
    final response = await app.request('/');
    expect(response.statusCode, 503);
    expect(context.timedOut, isTrue);
    wait.complete();
    await finished.future;
    await Future<void>.delayed(Duration.zero);
    expect(context.response, same(response));
    expect(response.headers['late'], isNull);
    expect(calls, 0);
  });

  test('流式响应超出生成时限仍可传输，正常关闭等待在途响应', () async {
    final stream = StreamController<List<int>>();
    final started = Completer<void>();
    stream.onListen = started.complete;
    final app = ElServer(requestTimeout: const Duration(milliseconds: 15))
      ..get('/', (c) => c.stream(stream.stream, headers: {'content-type': 'text/event-stream'}));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      final future = req.close();
      await started.future.timeout(const Duration(seconds: 1));
      expect(server.activeRequests, 1);
      var closed = false;
      final closing = server.close().then((_) {
        closed = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(closed, isFalse);
      stream.add([65, 66]);
      await stream.close();
      final res = await future;
      expect(res.statusCode, 200);
      expect(await res.expand((chunk) => chunk).toList(), [65, 66]);
      await closing.timeout(const Duration(seconds: 1));
      expect(server.activeRequests, 0);
    } finally {
      if (!stream.isClosed) unawaited(stream.close());
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('真实 HTTP 超时返回 503，随后回收空闲 Keep-Alive 连接', () async {
    final gate = Completer<void>();
    final app =
        ElServer(requestTimeout: const Duration(milliseconds: 20), idleTimeout: const Duration(milliseconds: 60))
          ..get('/', (c) async {
            await gate.future;
            return c.text('late');
          });
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final socket = await Socket.connect(server.host, server.port);
    try {
      socket.write('GET / HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n\r\n');
      await socket.flush();
      final data = await utf8.decoder.bind(socket).join().timeout(const Duration(seconds: 2));
      expect(data, startsWith('HTTP/1.1 503'));
      expect(data.toLowerCase(), isNot(contains('connection: close')));
      expect(server.activeRequests, 0);
    } finally {
      gate.complete();
      socket.destroy();
      await server.close(force: true);
    }
  });
}

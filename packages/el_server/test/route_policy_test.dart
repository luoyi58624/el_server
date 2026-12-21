import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('配置在中间件前生效，且动态挂载、普通请求及分块请求遵循各自的上限', () async {
    final app = ElServer(maxBodySize: 2, maxMultipartSize: 20);
    final child = ElRouter();
    Future<ElResponse> echo(ElContext c) async => c.text(await c.req.text());
    child.post('/big', echo, options: const ElRouteOptions(maxBodySize: 8));
    app.route('/api', child);
    child.post('/small', echo, options: const ElRouteOptions(maxBodySize: 1));
    app.post('/big', echo);
    var entered = false;
    app.use((c, next) {
      entered = true;
      return next();
    });
    expect((await app.request('/api/small', method: 'POST', body: 'xx')).statusCode, 413);
    expect(entered, isFalse);
    expect((await app.request('/api/big', method: 'POST', body: 'hello')).statusCode, 200);
    expect((await app.request('/big', method: 'POST', body: 'hello')).statusCode, 413);
    final res = await app.request(
      '/api/small',
      method: 'POST',
      headers: {'content-type': 'multipart/form-data; boundary=a'},
      body: Stream.fromIterable([
        [1],
        [2],
      ]),
    );
    expect(res.statusCode, 413);
    expect(() => app.post('/bad', echo, options: const ElRouteOptions(maxBodySize: -1)), throwsRangeError);
    expect(
      () => app.get('/bad', echo, options: const ElRouteOptions(requestTimeout: Duration.zero)),
      throwsArgumentError,
    );
  });

  test('路由时限覆盖全局且包括前置中间件；迟到的 next 不进入处理器', () async {
    final reason = Completer<ElCancelReason>();
    var called = false;
    final app = ElServer(requestTimeout: null)
      ..use((c, next) async {
        reason.complete(await c.cancelled);
        return next();
      })
      ..get('/', (c) {
        called = true;
        return c.text('late');
      }, options: const ElRouteOptions(requestTimeout: Duration(milliseconds: 20)));
    final response = await app.request('/', method: 'HEAD');
    expect(response.statusCode, 503);
    expect(await reason.future, ElCancelReason.timeout);
    expect(called, isFalse);
  });

  test('真实 HTTP：客户端上传中断，业务收到取消通知', () async {
    final entered = Completer<void>();
    final notified = Completer<ElCancelReason>();
    final app = ElServer()
      ..post('/', (c) async {
        entered.complete();
        unawaited(c.cancelled.then(notified.complete));
        await c.req.bytes();
        return c.text('done');
      });
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final socket = await Socket.connect(server.host, server.port);
    try {
      socket.write('POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 100\r\n\r\nx');
      await socket.flush();
      await entered.future;
      socket.destroy();
      expect(await notified.future.timeout(const Duration(seconds: 1)), ElCancelReason.disconnected);
    } finally {
      socket.destroy();
      await server.close(force: true);
    }
  });

  test('真实 HTTP：流式响应中断会通知业务', () async {
    final notified = Completer<ElCancelReason>();
    final app = ElServer()
      ..get('/', (c) {
        unawaited(c.cancelled.then(notified.complete));
        return c.sse(Stream.periodic(const Duration(milliseconds: 10), (i) => ElSseEvent(data: i)));
      });
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      final response = await req.close();
      await response.first;
      client.close(force: true);
      expect(await notified.future.timeout(const Duration(seconds: 1)), ElCancelReason.disconnected);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('正常传输不会触发取消，路由可单独延长时限', () async {
    late ElContext context;
    final app = ElServer(requestTimeout: const Duration(milliseconds: 1))
      ..get('/', (c) async {
        context = c;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        return c.text('ok');
      }, options: const ElRouteOptions(requestTimeout: Duration(seconds: 2)));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      expect(await utf8.decodeStream(await req.close()), 'ok');
      expect(context.isCancelled, isFalse);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}

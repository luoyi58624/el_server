import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:el_server/websocket.dart';
import 'package:test/test.dart';

void main() {
  test('SSE 保留多行和末尾空行，支持 JSON、ID 和重连时间', () async {
    final app = ElServer()
      ..use(compress(minSize: 0))
      ..get(
        '/',
        (c) => c.sse(
          Stream.fromIterable(const [
            ElSseEvent(data: '一\r\n二\r三\n', event: 'tick', id: '7', retry: Duration(seconds: 2)),
            ElSseEvent(data: {'n': 1}),
          ]),
        ),
      );
    final res = await app.request('/', headers: {'accept-encoding': 'gzip'});
    expect(res.headers['content-type'], 'text/event-stream; charset=utf-8');
    expect(res.headers['content-encoding'], isNull);
    expect(
      await res.readAsString(),
      'event: tick\nid: 7\nretry: 2000\ndata: 一\ndata: 二\ndata: 三\ndata: \n\ndata: {"n":1}\n\n',
    );
  });

  test('SSE 拒绝非法事件元数据', () async {
    for (final event in const [
      ElSseEvent(data: '', event: 'bad\nevent'),
      ElSseEvent(data: '', id: 'bad\r'),
      ElSseEvent(data: '', retry: Duration(milliseconds: -1)),
    ]) {
      final app = ElServer()..get('/', (c) => c.sse(Stream.value(event)));
      final response = await app.request('/');
      await expectLater(response.readAsString(), throwsArgumentError);
    }
  });

  test('SSE 取消订阅会通知上游，不预读事件', () async {
    final events = StreamController<ElSseEvent>();
    final app = ElServer()..get('/', (c) => c.sse(events.stream));
    final res = await app.request('/');
    expect(events.hasListener, isFalse);
    final sub = res.read().listen((_) {});
    expect(events.hasListener, isTrue);
    await sub.cancel();
    expect(events.hasListener, isFalse);
    await events.close();
  });

  test('真实 SSE 首条事件立即送达，客户端断开后停止上游', () async {
    final cancelled = Completer<void>();
    final source = StreamController<ElSseEvent>();
    late Timer timer;
    source.onListen = () {
      timer = Timer.periodic(const Duration(milliseconds: 15), (t) => source.add(ElSseEvent(data: t.tick)));
    };
    source.onCancel = () {
      timer.cancel();
      cancelled.complete();
    };
    final app = ElServer()..get('/', (c) => c.sse(source.stream));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'))).close();
      expect(await utf8.decoder.bind(res).transform(const LineSplitter()).first, 'data: 1');
      client.close(force: true);
      await cancelled.future.timeout(const Duration(seconds: 1));
    } finally {
      client.close(force: true);
      if (source.hasListener) timer.cancel();
      unawaited(source.close());
      await server.close(force: true);
    }
  });

  test('强制关闭服务取消空闲 SSE，不等待业务的下一条消息', () async {
    final source = StreamController<ElSseEvent>();
    final cancelled = Completer<void>();
    source.onCancel = cancelled.complete;
    source.onListen = () => source.add(const ElSseEvent(data: 'connected'));
    final app = ElServer()..get('/', (c) => c.sse(source.stream));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      final response = await req.close();
      expect(response.statusCode, 200);
      await server.close(force: true);
      await cancelled.future.timeout(const Duration(seconds: 1));
    } finally {
      unawaited(source.close());
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('WS 普通 HTTP 返回 400，先执行认证，外层中间件可拦截升级', () async {
    var opened = false;
    final app = ElServer()
      ..use((c, next) async {
        final response = await next();
        if (c.query.containsKey('deny')) return c.text('denied', statusCode: 403);
        return response;
      })
      ..ws('/ws', (c, s) {
        opened = true;
      }, middleware: [bearerAuth(verify: (token, _) => token == 'valid')]);
    expect((await app.request('/ws')).statusCode, 401);
    const headers = {'authorization': 'Bearer valid'};
    expect((await app.request('/ws', headers: headers)).statusCode, 400);
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    try {
      final url = 'ws://127.0.0.1:${server.port}/ws';
      await expectLater(WebSocket.connect(url), throwsA(isA<WebSocketException>()));
      await expectLater(WebSocket.connect('$url?deny', headers: headers), throwsA(isA<WebSocketException>()));
      expect(opened, isFalse);
    } finally {
      await server.close(force: true);
    }
  });

  test('子路由 WS 握手、双向消息与服务关闭', () async {
    final chat = ElRouter()
      ..ws('/:room', (c, socket) {
        socket.listen((message) => socket.add('${c.param("room")}:$message'));
      });
    final app = ElServer()
      ..use(requestId())
      ..use(compress())
      ..route('/ws', chat);
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws/test');
    final messages = StreamIterator(client);
    try {
      client.add('hello');
      expect(await messages.moveNext(), isTrue);
      expect(messages.current, 'test:hello');
      await server.close();
      expect(await messages.moveNext(), isFalse);
      expect(client.closeCode, WebSocketStatus.goingAway);
    } finally {
      await messages.cancel();
      await client.close();
      await server.close(force: true);
    }
  });
}

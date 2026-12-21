import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  const headers = {'content-type': 'multipart/form-data; boundary="abc"'};
  const start =
      '--abc\r\nContent-Disposition: form-data; name="upload"; filename="../a.txt"\r\nContent-Type: text/plain\r\n\r\n';
  const end = '\r\n--abc--\r\n';
  ElRequest req(Stream<List<int>> source) => ElRequest('POST', Uri.parse('/'), headers: headers, bodyContent: source);
  Stream<List<int>> split(String body) => Stream.fromIterable(utf8.encode(body).map((byte) => [byte]));
  Matcher http(int status) => throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'status', status));

  test('保留带引号的 boundary 大小写，格式错误返回 400', () async {
    ElRequest form(String value) => ElRequest(
      'POST',
      Uri.parse('/'),
      headers: {'content-type': 'multipart/form-data; boundary=$value'},
      bodyContent: split('$start$end'.replaceAll('--abc', '--AbC')),
    );
    expect(await form('"AbC"').multipartStream().length, 1);
    await expectLater(form('"AbC').multipartStream().length, http(400));
  });

  test('流式落盘时请求截断应保留 400 并能清理半成品', () async {
    final root = await Directory('.temp').create(recursive: true);
    final dir = await root.createTemp('stream-upload-');
    final file = File('${dir.path}/data.bin');
    Future<void> save() async {
      await for (final part in req(split('${start}broken')).multipartStream()) {
        await part.saveTo(file.path);
      }
    }

    try {
      await expectLater(save(), http(400));
      expect(await file.exists(), isFalse);
      await for (final part in req(split('${start}abc$end')).multipartStream()) {
        expect(await part.saveTo(file.path), 3);
      }
      await expectLater(save(), throwsA(isA<FileSystemException>()));
      expect(await file.readAsString(), 'abc');
    } finally {
      if (await file.exists()) await file.delete();
      await dir.delete();
    }
  });

  test('在请求结束之前就能消费文件首块；等待消费者写入时不会请求后续块', () async {
    final first = Completer<void>();
    final resume = Completer<void>();
    var advanced = false;
    Stream<List<int>> source() async* {
      yield utf8.encode('${start}A');
      advanced = true;
      yield utf8.encode('B$end');
    }

    final result = <int>[];
    Future<void> consume() async {
      await for (final part in req(source()).multipartStream()) {
        expect(part.filename, 'a.txt');
        expect(part.name, 'upload');
        await for (final bytes in part.read()) {
          result.addAll(bytes);
          if (!first.isCompleted) {
            first.complete();
            await resume.future;
          }
        }
      }
    }

    final task = consume();
    await first.future;
    expect(advanced, isFalse);
    expect(result, [65]);
    resume.complete();
    await task;
    expect(utf8.decode(result), 'AB');
  });

  test('单字节分块，多字段、中文、伪边界、空内容和跳过的 part', () async {
    const data = '你好--abc\r\n--abcXYZ\r\n\r\nend';
    const body = '$start$data\r\n--abc\r\nContent-Disposition: form-data; name="a"\r\n\r\n$end';
    final map = await req(split(body)).multipart();
    expect(map.file('upload')!.asString(), data);
    expect(map.field('a'), '');
    final names = <String>[];
    await for (final part in req(split(body)).multipartStream()) {
      names.add(part.name);
      if (part.filename == null) expect(await part.text(), '');
    }
    expect(names, ['upload', 'a']);
  });

  test('分块超限、错误类型、残缺边界和头部过大可终止，未消费文件也检查限额', () async {
    final data = '${start}12345$end';
    await expectLater(req(split(data)).multipartStream(maxFileSize: 4).drain<void>(), http(413));
    await expectLater(req(split(data)).multipartStream(maxTotalSize: data.length - 1).drain<void>(), http(413));
    await expectLater(req(split(data)).multipartStream(allowedMimeTypes: ['image/*']).drain<void>(), http(415));
    await expectLater(req(split('${start}cut')).multipartStream().drain<void>(), http(400));
    await expectLater(req(split(data.replaceFirst('name="upload"; ', ''))).multipart(), http(400));
    await expectLater(req(Stream.value(utf8.encode('--abc\r\n${"x" * 17000}\r\n\r\n$end'))).multipart(), http(413));
  });

  test('分块上传超限仍由路由返回 413，读取过的请求体不会被再次使用', () async {
    final app = ElServer()
      ..post('/', (c) async {
        await for (final part in c.req.multipartStream(maxFileSize: 1)) {
          await part.read().drain<void>();
        }
        return c.text('ok');
      });
    final response = await app.request('/', method: 'POST', headers: headers, body: split('${start}abc$end'));
    expect(response.statusCode, 413);
    final request = req(split('${start}a$end'));
    await request.multipartStream().drain<void>();
    await expectLater(request.bytes(), throwsStateError);
  });
}

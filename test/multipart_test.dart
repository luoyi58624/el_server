import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

const boundary = '----testboundary';

String multipartBody(List<String> parts) {
  return '--$boundary\r\n${parts.join('\r\n--$boundary\r\n')}\r\n--$boundary--\r\n';
}

String fieldPart(String name, String value) {
  return 'Content-Disposition: form-data; name="$name"\r\n\r\n$value';
}

String filePart(String name, String filename, String content, {String mime = 'text/plain'}) {
  return 'Content-Disposition: form-data; name="$name"; filename="$filename"\r\n'
      'Content-Type: $mime\r\n\r\n'
      '$content';
}

Future<ElMultipartFormData> parse(String body, {int? maxFileSize, int? maxTotalSize, List<String>? allowedMimeTypes}) {
  final req = ElRequest(
    'POST',
    Uri.parse('http://localhost/upload'),
    headers: {'content-type': 'multipart/form-data; boundary=$boundary'},
    bodyContent: body,
  );
  return req.multipart(maxFileSize: maxFileSize, maxTotalSize: maxTotalSize, allowedMimeTypes: allowedMimeTypes);
}

void main() {
  test('解析字段与文件', () async {
    final form = await parse(
      multipartBody([fieldPart('title', 'hello'), filePart('avatar', 'a.png', 'PNGDATA', mime: 'image/png')]),
    );
    expect(form.field('title'), 'hello');
    final file = form.file('avatar');
    expect(file, isNotNull);
    expect(file!.filename, 'a.png');
    expect(file.originalFilename, 'a.png');
    expect(file.contentType, 'image/png');
    expect(file.asString(), 'PNGDATA');
    expect(file.size, 7);
  });

  test('多个同名文件', () async {
    final form = await parse(
      multipartBody([
        filePart('imgs', '1.png', 'A', mime: 'image/png'),
        filePart('imgs', '2.png', 'B', mime: 'image/png'),
      ]),
    );
    expect(form.filesOf('imgs').length, 2);
    expect(form.filesOf('imgs')[0].asString(), 'A');
    expect(form.filesOf('imgs')[1].asString(), 'B');
  });

  test('同名多个字段', () async {
    final form = await parse(multipartBody([fieldPart('tag', 'a'), fieldPart('tag', 'b')]));
    expect(form.fieldsOf('tag'), ['a', 'b']);
    expect(form.field('tag'), 'a');
  });

  test('字段与文件同名共存 has', () async {
    final form = await parse(multipartBody([fieldPart('x', 'v'), filePart('x', 'f.txt', 'F')]));
    expect(form.has('x'), isTrue);
    expect(form.field('x'), 'v');
    expect(form.file('x'), isNotNull);
  });

  test('文件名清洗（fakepath / 路径穿越）', () async {
    final form = await parse(
      multipartBody([filePart('a', r'C:\fakepath\1.png', 'A'), filePart('b', '../../etc/passwd', 'B')]),
    );
    expect(form.file('a')!.filename, '1.png');
    expect(form.file('b')!.filename, 'passwd');
  });

  test('maxFileSize 超限抛错', () {
    expect(
      () => parse(multipartBody([filePart('f', 'big.txt', '12345')]), maxFileSize: 4),
      throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'statusCode', 413)),
    );
  });

  test('maxTotalSize 超限抛错', () {
    expect(
      () => parse(multipartBody([fieldPart('a', '12345'), filePart('f', 'b.txt', '12345')]), maxTotalSize: 6),
      throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'statusCode', 413)),
    );
  });

  test('allowedMimeTypes 通配放行与拒绝', () {
    expect(
      () => parse(multipartBody([filePart('f', 'a.png', 'P', mime: 'image/png')]), allowedMimeTypes: ['image/*']),
      returnsNormally,
    );
    expect(
      () => parse(multipartBody([filePart('f', 'a.pdf', 'P', mime: 'application/pdf')]), allowedMimeTypes: ['image/*']),
      throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'statusCode', 415)),
    );
  });

  test('无 filename 的参数视为字段', () async {
    final form = await parse(multipartBody(['Content-Disposition: form-data; name="plain"\r\n\r\nvalue']));
    expect(form.field('plain'), 'value');
    expect(form.files, isEmpty);
  });

  test('二进制内容（含 \r\n 与假 boundary）不破坏解析', () async {
    final binary = 'AB\r\nCD\r\n--fake\r\nEF';
    final form = await parse(multipartBody([filePart('bin', 'x.bin', binary, mime: 'application/octet-stream')]));
    expect(form.file('bin')!.asString(), binary);
  });

  test('带引号 boundary 合法', () async {
    final req = ElRequest(
      'POST',
      Uri.parse('http://localhost/upload'),
      headers: {'content-type': 'multipart/form-data; boundary="$boundary"'},
      bodyContent: multipartBody([filePart('f', 'a.txt', 'DATA')]),
    );
    final form = await req.multipart();
    expect(form.file('f')!.asString(), 'DATA');
  });

  test('content-type 错误返回 415', () {
    final req = ElRequest(
      'POST',
      Uri.parse('http://localhost/u'),
      headers: {'content-type': 'text/plain'},
      bodyContent: 'a',
    );
    expect(() => req.multipart(), throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'statusCode', 415)));
  });

  test('缺少 boundary 返回 400', () {
    final req = ElRequest(
      'POST',
      Uri.parse('http://localhost/u'),
      headers: {'content-type': 'multipart/form-data'},
      bodyContent: 'a',
    );
    expect(() => req.multipart(), throwsA(isA<ElHttpException>().having((e) => e.statusCode, 'statusCode', 400)));
  });

  test('saveTo 写入文件', () async {
    final form = await parse(multipartBody([filePart('f', 'a.txt', 'HELLO')]));
    final file = form.file('f')!;
    final tmp = File('${Directory.current.path}/.el_mp_test_${DateTime.now().microsecondsSinceEpoch}.txt');
    await file.saveTo(tmp.path);
    expect(tmp.readAsStringSync(), 'HELLO');
    tmp.deleteSync();
  });

  test('handler 集成：multipart 文件上传全链路', () async {
    final app = ElServer()
      ..post('/upload', (c) async {
        final form = await c.req.multipart(maxFileSize: 1024);
        final f = form.file('apk');
        if (f == null) return c.json({'error': 'no file'}, statusCode: 400);
        return c.json({'filename': f.filename, 'size': f.size});
      });
    final res = await app.request(
      '/upload',
      method: 'POST',
      headers: {'content-type': 'multipart/form-data; boundary=$boundary'},
      body: multipartBody([filePart('apk', 'app.apk', 'BINARYDATA')]),
    );
    expect(res.statusCode, 200);
    expect(jsonDecode(await res.readAsString()), {'filename': 'app.apk', 'size': 10});
  });
}

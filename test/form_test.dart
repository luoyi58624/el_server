import 'dart:convert';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  ElServer appWithRoute() {
    return ElServer()..post('/login', (c) async => c.json((await c.req.formData()).toMap()));
  }

  Future<Map<String, dynamic>> postForm(ElServer app, String body, {String? contentType}) async {
    final res = await app.request(
      '/login',
      method: 'POST',
      headers: {'content-type': contentType ?? 'application/x-www-form-urlencoded'},
      body: body,
    );
    return (jsonDecode(await res.readAsString()) as Map).cast<String, dynamic>();
  }

  test('解析基本字段', () async {
    final app = appWithRoute();
    final res = await app.request(
      '/login',
      method: 'POST',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: 'username=alice&age=30',
    );
    expect(res.statusCode, 200);
    expect(res.headers['content-type'], 'application/json');
    expect(jsonDecode(await res.readAsString()), {'username': 'alice', 'age': '30'});
  });

  test('URL 编码解码（+ 空格 / percent / 中文）', () async {
    final app = appWithRoute();
    final res = await app.request(
      '/login',
      method: 'POST',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: 'name=John+Doe&city=%E5%8C%97%E4%BA%AC&note=a%26b',
    );
    expect(jsonDecode(await res.readAsString()), {'name': 'John Doe', 'city': '北京', 'note': 'a&b'});
  });

  test('content-type 错误抛 FormatException（走 500）', () async {
    final app = appWithRoute();
    final res = await app.request('/login', method: 'POST', headers: {'content-type': 'text/plain'}, body: 'a=1');
    expect(res.statusCode, 500);
  });

  test('空 body 返回空表单', () async {
    final app = appWithRoute();
    final res = await app.request(
      '/login',
      method: 'POST',
      headers: {'content-type': 'application/x-www-form-urlencoded'},
    );
    expect(jsonDecode(await res.readAsString()), {});
  });

  test('带 charset 参数的 content-type 合法', () async {
    final app = appWithRoute();
    final res = await app.request(
      '/login',
      method: 'POST',
      headers: {'content-type': 'application/x-www-form-urlencoded; charset=utf-8'},
      body: 'a=1',
    );
    expect(jsonDecode(await res.readAsString()), {'a': '1'});
  });

  test('ElFormData API：[]/get/has/keys/values/entries/toMap', () {
    final form = ElFormData({'username': 'alice', 'age': '30'});
    expect(form['username'], 'alice');
    expect(form['missing'], isNull);
    expect(form.get('email', 'default@example.com'), 'default@example.com');
    expect(form.get('username'), 'alice');
    expect(form.has('age'), isTrue);
    expect(form.has('missing'), isFalse);
    expect(form.keys, containsAll(['username', 'age']));
    expect(form.values, containsAll(['alice', '30']));
    expect(form.entries.length, 2);
    expect(form.toMap(), {'username': 'alice', 'age': '30'});
  });

  test('ElFormData 不可变', () {
    final form = ElFormData({'a': '1'});
    expect(() => form.toMap()['b'] = '2', throwsUnsupportedError);
  });

  test('ElFormData 相等性', () {
    expect(ElFormData({'a': '1'}), ElFormData({'a': '1'}));
    expect(ElFormData({'a': '1'}) == ElFormData({'a': '2'}), isFalse);
  });

  test('postForm 辅助：自定义 content-type', () async {
    final app = appWithRoute();
    expect(await postForm(app, 'x=1', contentType: 'application/x-www-form-urlencoded; charset=utf-8'), {'x': '1'});
  });
}

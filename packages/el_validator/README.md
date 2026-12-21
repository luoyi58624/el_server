# el_validator

[el_server](../el_server) 的可选请求校验插件。规则可独立使用，无需生成代码或注册全局中间件。

## 上手

目前使用本地源码。在与仓库同级的 Dart 工程中添加两个包：

```sh
dart pub add "el_server@{path: ../el_server/packages/el_server}" "el_validator@{path: ../el_server/packages/el_validator}"
```

```dart
import 'package:el_server/el_server.dart';
import 'package:el_validator/el_validator.dart';

Future<void> main() async {
  final app = ElServer();
  final user = v.object({
    'name': v.string().trim().min(2).max(20),
    'age': v.int().min(18).optional(),
    'emails': v.list(v.string().email()).min(1),
  }, strict: true);
  app.post('/users', (c) async => c.json(await c.validateJson(user)));
  await app.serve(host: '127.0.0.1', port: 8081);
}
```

从仓库根目录执行 `cd example`、`dart pub get`、`dart run bin/main.dart`，
打开[交互示例](http://127.0.0.1:8080/#validateJson)，可直接编辑请求并查看 Dart 和 Fetch 代码。

## 数据来源

| 调用 | 行为 |
| --- | --- |
| `await c.validateJson(schema)` | 接受任意 JSON 顶层值。默认严格匹配，传 `coerce: true` 可转换数字和布尔文本。 |
| `c.validateParams(schema)` | 路径参数，例如 `/users/:id` 中的 `id`。 |
| `c.validateQuery(schema)` | `?id=1&id=2` 配合 `v.list(v.int())` 得到 `[1, 2]`；重复的单值参数报错。 |
| `c.validateHeaders(schema)` | 字段名不区分大小写，多值头使用列表。一般不启用严格对象模式。 |
| `await c.validateForm(schema)` | URL 编码的单值表单，遵循 `req.formData()` 的同名字段语义，不处理文件。 |

除 JSON 外各来源使用对象规则，按声明转换文本：整数不截断小数，布尔只认 `true` 和 `false`。
JSON 和表单都会消费请求体，不要再调用 `req.json()` 或 `req.formData()`。

## 组合和类型映射

```dart
final paging = v.object({
  'page': v.int().min(1),
  'size': v.int().min(1).max(50),
}).map((row) => (page: row['page'] as int, size: row['size'] as int));

app.get('/users', (c) {
  final p = c.validateQuery(paging);
  return c.json({'offset': (p.page - 1) * p.size, 'limit': p.size});
});
```

- `schema.parse(value)` 可脱离请求使用。`map(User.fromJson)` 也可返回自己的模型，映射时只收到通过校验的字段。
- `v.object` 默认丢弃额外字段，传 `strict: true` 改为拒绝。字段默认必填；`optional()` 允许缺失，`nullable()` 允许显式 null，可组合。
- `string()` 支持 `trim()`、`email()`、`oneOf(['web', 'app'])`。规则按声明顺序执行。
- `min()` / `max()` 对字符串按 Unicode 码点、列表按项数、`int()` 和 `number()` 按数值检查，含端点。
- `refine((value) => value.isEven, message: '需要偶数')` 可追加业务断言，错误文本会发给客户端。
- `schema.toJsonSchema()` 导出输入规则快照，供文档工具复用。自定义断言、文本转换和结果映射不序列化，建议把模型映射放在最后。

## 错误响应

例如提交 `{"name":"小林","emails":["a@example.com","oops"]}`，默认响应为 HTTP 422：

```json
{
  "error": "validation_failed",
  "source": "json",
  "issues": [
    {"path": ["emails", 1], "code": "email", "message": "邮箱格式不正确"}
  ]
}
```

每次最多收集 32 个错误，路径里的下标从 0 开始。非法 JSON、请求体过大、媒体类型错误仍分别返回 400、413、415。
自定义 `app.onError` 优先于默认响应；可在处理器中加 `if (error is ElValidationException) return error.toResponse();`，
也可自行读取 `error.issues` 和 `error.source`。独立 `parse()` 失败同样抛出该异常，但没有请求来源。

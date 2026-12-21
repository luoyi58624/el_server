# el_server

简洁的 Hono 风格 Dart Web 框架，构建在 `dart:io` 之上。

- **分段 Trie 路由**：静态段 > 参数段 > 通配段
- **洋葱中间件**：koa-compose 风格，支持路径作用域与提前终止
- **上下文一体化**：请求读取、参数解析、响应生成都收敛在 `ElContext`
- **零 HTTP 依赖测试**：`handle()` / `request()` 直接跑完整请求链路，无需起端口

## 本地开发

在 el_log 发布前，请将 el_log 与 el_server 放在同一级目录。在本项目根目录新建 `pubspec_overrides.yaml`：

```yaml
dependency_overrides:
  el_log:
    path: ../el_log
```

示例是独立包，在 `example/pubspec_overrides.yaml` 中使用相同配置，路径改为 `../../el_log`。这两个本地文件不提交。

```sh
dart pub get
dart run melos run check
cd example
dart run bin/main.dart
```

## 快速开始

```dart
import 'dart:io';

import 'package:el_server/el_server.dart';

void main() async {
  final app = ElServer();

  app.get('/', (c) => c.text('Hello, el_server!'));

  await app.serve(port: 8080);
}
```

## 路由

支持参数、通配与静态优先匹配：

```dart
app.get('/users/:id', (c) => c.json({'id': c.param('id')})); // GET /users/123
app.get('/static/*filepath', (c) => c.text(c.param('filepath'))); // 捕获剩余路径
app.get('/files/*', (c) => c.text('file')); // 通配，不捕获
app.post('/users', (c) async => c.json(await c.req.json())); // 解析 JSON body
```

注册方法：`get` / `post` / `put` / `delete` / `patch` / `head` / `options`。
未注册 HEAD 路由时，HEAD 请求自动降级为 GET。

### 分组与路由级中间件

```dart
app.group('/api', (api) {
  api.use(logger());
  api.group('/users', (users) {
    users.get('/:id', getUser);
    users.delete('/:id', deleteUser, middleware: [auth, admin]);
  });
});
```

分组同步注册，可嵌套。先执行前缀中间件，再按列表顺序执行当前路由的中间件。
同一方法的等价路径（如 /users/:id 与 /users/:name）注册时抛出 StateError。
路径存在但方法不匹配时返回 405 和 Allow；路径不存在时才调用 notFound。
group 和 route 使用注册时的路由快照，onError 和 notFound 由主应用配置。

## 请求

```dart
app.get('/search', (c) async {
  final q = c.queryParam('q', 'default'); // 查询参数（带默认值）
  final page = c.queryParam('page');
  return c.json({'q': q, 'page': page});
});
```

- `c.req.json()` / `c.req.text()`：读取请求体（一次性）
- `c.method` / `c.path` / `c.query` / `c.headers`：请求信息
- `c.raw`：底层 `HttpRequest`（WebSocket 升级等）

## 中间件

中间件必须返回 ElResponse，不需要后处理时直接写 `return next();`。

洋葱模型：`await next()` 之前的代码在 handler 前执行，之后在 handler 后执行。

```dart
app.use((c, next) async {
  print('${c.method} ${c.path}');
  final response = await next(); // 继续处理
  print(response.statusCode);
  return response;
});

// 路径作用域中间件：只作用于 /api 及其子路径
app.use(auth, path: '/api');

// 中间件内直接返回响应可提前终止
app.use((c, next) => c.json({'error': 'blocked'}, statusCode: 403));
```

中间件之间通过 `c.set('key', value)` / `c.get<T>('key')` 传递数据。

## 错误处理

业务层可以直接抛出 `throw ElHttpException(404, '用户不存在');`。默认返回指定的状态码和纯文本消息，其他异常默认返回 500。
自定义 onError 优先处理所有异常，原始堆栈可通过 `c.stackTrace` 获取。

```dart
app.notFound((c) => c.json({'error': 'not found'}, statusCode: 404));

app.onError((error, c) {
  return c.json({'error': '$error'}, statusCode: 500);
});
```

错误在中间件链内捕获，外层中间件的 after 阶段仍会执行（可在 `c.error` 中检查错误）。

## 子应用与响应

```dart
final api = ElServer()
  ..use(auth)
  ..get('/users', (c) => c.json({'users': []}));

final app = ElServer()..route('/api/v1', api); // GET /api/v1/users
```

```dart
c.json(obj, statusCode: 201);  // JSON 响应
c.text('ok');                  // 纯文本
c.html('<h1>Hi</h1>');         // HTML
c.redirect('/login', 302);     // 重定向
c.stream(file.openRead());     // 流式（文件下载 / SSE）
c.notFound();                  // 404
```

## 测试

无需启动端口即可跑完整请求链路：

```dart
final res = await app.request('/users/123');
final res = await app.request('/users', method: 'POST', body: '{"name":"a"}');
```

也可以 `await app.handle(ElRequest('GET', Uri.parse('http://localhost/users/1')))`。

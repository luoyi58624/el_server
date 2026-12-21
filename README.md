# el_server

简洁的 Hono 风格 Dart Web 框架，构建在 `dart:io` 之上。

- **分段 Trie 路由**：静态段 > 参数段 > 通配段
- **洋葱中间件**：koa-compose 风格，支持路径作用域与提前终止
- **上下文一体化**：请求读取、参数解析、响应生成都收敛在 `ElContext`
- **零 HTTP 依赖测试**：`handle()` / `request()` 直接跑完整请求链路，无需起端口

## 安装与上手

需要 [Dart SDK](https://dart.dev/get-dart) 3.14 或以上的 3.x 版本，可用 `dart --version` 检查。

### 1. 创建项目，添加本地依赖

在 `el_server` 仓库的**上一级**执行。新项目与仓库同级，本地依赖指向仓库内的核心包：

```sh
dart create -t console hello_server
cd hello_server
dart pub add "el_server@{path: ../el_server/packages/el_server}"
```

如果已有 Dart 项目，直接在项目根目录执行最后一条命令，把路径改为实际的源码位置。

### 2. 编写第一个 HTTP 服务

新建 `bin/hello.dart`，创建服务，注册一个 GET 路由，并监听本机的 8081 端口：

```dart
import 'dart:io';

import 'package:el_server/el_server.dart';

Future<void> main() async {
  final app = ElServer();
  app.get('/hello', hello);

  await app.serve(host: InternetAddress.loopbackIPv4, port: 8081);
  print('http://127.0.0.1:8081/hello');
}

/// 每次访问 GET /hello 都会调用这个函数。
ElResponse hello(ElContext c) {
  return c.json({'message': 'Hello, el_server!'});
}
```

### 3. 启动并验证

```sh
dart run bin/hello.dart
```

访问 [http://127.0.0.1:8081/hello](http://127.0.0.1:8081/hello)，应收到 HTTP 200 和 `{"message":"Hello, el_server!"}`。按 `Ctrl + C` 停止服务。

在上述页面打开浏览器控制台，即可用原生 Fetch 调用同一接口，不需要安装前端依赖：

```js
const response = await fetch('/hello');
if (!response.ok) throw new Error('HTTP ' + response.status);
const data = await response.json();
console.log(data.message);
```

也可以从仓库根目录进入 `example`，运行 `dart pub get` 后直接启动 [bin/hello.dart](example/bin/hello.dart)，无需另建项目。

## 按需导入

普通 REST 接口只需 `package:el_server/el_server.dart`，包含核心路由、通用中间件、表单、文件上传、SSE 和字段转换。
认证与静态服务不再从该入口导出。以下都是同一个包，按需增加导入即可，无需另装依赖：

```dart
import 'package:el_server/auth.dart';      // Basic、Bearer、JWT
import 'package:el_server/static.dart';    // serveStatic、DotFiles
import 'package:el_server/websocket.dart'; // ElRouter.ws
```

## 交互示例

```sh
cd example
dart pub get
dart run bin/main.dart
```

- 打开 [交互示例](http://127.0.0.1:8080/)：右侧目录可定位 32 个示例，修改参数后发送真实请求，查看状态码、耗时、响应头和响应体。手机端从顶部打开目录。
- [Scalar 接口文档](http://127.0.0.1:8080/docs) 可直接调试商品查询和预览接口；[OpenAPI JSON](http://127.0.0.1:8080/openapi.json) 只收录商品示例，不包含调试台接口。
- 每节可切换「Dart」与「Fetch」。Fetch 代码随输入更新，可直接复制到示例页控制台运行。上传示例需先选文件，JWT 示例会在运行时登录，不复制实际令牌。
- 入门示例默认展示完整代码，其余示例展示 [demos.dart](example/bin/demos.dart) 中的实际路由。点击「完整示例」再复制，可在 example 下另存为 `bin/sample.dart`，运行 `dart run bin/sample.dart`，独立监听 8081。修改路由后重启示例服务以刷新代码。
- [调试台](http://127.0.0.1:8080/dashboard.html) 保留请求测试器、用户分页和文件上传。演示账号为 `admin` / `123456`，仅供本机开发；示例默认使用回环地址，端口可通过 `PORT` 指定。
- `el_storage 1.0.0` 使用新的明文 JSON 目录 `example/el_server_example_v1/`，不会读写旧的 `el_server_example/`。可用 `EL_EXAMPLE_DATA` 指定新目录的父路径。交互示例中的上传只读元数据，调试台上传会保存到 `example/uploads/`。

[HTTP 性能测试与复现步骤](benchmark/README.md)：使用 oha 对比不同运行时、多 isolate 和大路由表。

## 本地开发

本仓库使用 Dart Pub Workspace 和 Melos。根工程只管理工作区，核心包不依赖插件。

| 包 | 用途 |
| --- | --- |
| [el_server](packages/el_server) | HTTP 框架，原有导入路径保持不变 |
| [el_openapi](packages/el_openapi) | OpenAPI 3.1、Scalar 在线调试，与 el_validator 共享校验规则 |
| [el_validator](packages/el_validator) | 请求参数校验、类型映射、结构化错误与 JSON Schema |
| [el_session](packages/el_session) | 会话管理（预留） |

在仓库根目录执行以下命令。插件暂不发布，`example` 与各包共享工作区依赖。

```sh
dart pub get
dart run melos list
dart run melos run check
```

## 可信代理与连接管理

```dart
final app = ElServer(
  // 示例：仅当本机回环地址上运行的是你管理的反向代理时使用。
  trustProxy: (address) => address.isLoopback,
  requestTimeout: const Duration(seconds: 30),
  idleTimeout: const Duration(seconds: 15),
);
```

- 默认忽略转发头。启用后，先验证 TCP 对端，再从右到左检查 X-Forwarded-For，遇到不可信地址或格式错误时停止。代理需覆盖外部传入的转发信息，或按相同顺序逐跳追加。
- `c.req.ip` 是解析后的客户端 IP；`protocol`、`hostname`、`secure` 表示外部请求，支持可信的 X-Forwarded-Proto 和 X-Forwarded-Host。`remoteAddress` 与 `uri` 保留直连信息。模拟请求可以向 `app.request()` 传入 `remoteAddress`。
- `requestTimeout` 默认 30 秒，设为 null 关闭。时限覆盖中间件、处理器及其等待的请求体读取，不覆盖响应体传输。超时直接返回 503，不再等待 onError；不会强制取消已经开始的 Future，也不能抢占同步代码。可用 `c.timedOut` 判断是否停止后续工作。
- `idleTimeout` 默认 15 秒，只作用于两次请求间的空闲 Keep-Alive 连接，设为 null 关闭。
- `await server.close()` 停止监听并等待在途响应发送完毕，`server.activeRequests` 显示当前请求数。长期 SSE 等连接需要由业务结束，或调用 `close(force: true)` 强制断开。

## 通用中间件与认证

```dart
app.use(requestId());
app.use(logger());
app.use(secureHeaders());
app.use(compress(minSize: 1024), path: '/public');
```

- 将 `requestId()` 放在日志之前，日志前缀、`c.requestId` 和响应的 `X-Request-Id` 会使用同一标识。只有网关已覆盖外部请求 ID 时才启用 `trustHeader: true`。
- `secureHeaders()` 补齐内容类型嗅探、嵌入、来源和窗口隔离相关的响应头，不覆盖业务设置。HSTS、CSP 由应用按部署策略配置。
- `compress()` 按 Accept-Encoding 协商 gzip，已知长度默认从 1024 字节起压缩，未知长度的文本流可分块压缩。跳过 SSE、范围响应、已有编码和 no-transform。建议仅对适合压缩的公开内容启用。

使用 `auth.dart` 中的 `bearerAuth` 校验普通令牌。下面的 `findUser` 由业务提供，凭据无效时返回 null：

```dart
final userKey = ElKey<User>('user');
app.use(bearerAuth(verify: (token, c) async {
  final user = await findUser(token);
  if (user == null) return false;
  c.write(userKey, user);
  return true;
}), path: '/private');
```

### 访问控制、限流与计时

```dart
app.use(serverTiming());
app.use(ipRestriction(allow: ['127.0.0.0/8', '::1'], deny: ['127.0.0.2']), path: '/admin');
app.use(rateLimit(limit: 60, duration: const Duration(minutes: 1)), path: '/api');
app.use(csrf(), path: '/account');
```

- `csrf()` 对 GET、HEAD、OPTIONS 之外的方法验证 Origin，只有缺失时才回退到 Referer。默认按直连 URI 同源比较，缺少可信来源返回 403。反向代理或独立前端可用 `csrf(origins: ['https://ui.example.com'])` 显式指定允许的来源（替代默认值）。仅在适用的浏览器端点上启用，非浏览器客户端可能不发送这两个头。参见 [OWASP 来源检查建议](https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html)。
- `ipRestriction` 支持单个地址或 CIDR；先拒绝 deny，再判断非空 allow。与默认限流键一样，使用可信代理处理后的 `c.req.ip`，不会自行信任转发头。IP 缺失时访问控制拒绝，限流则共用一个桶。
- `rateLimit` 在每个键首次访问时开始计时，固定窗口内超限返回 429 和 Retry-After（秒），剩余次数见 X-RateLimit-Remaining。可通过 `key: (c) => ...` 使用已验证的用户 ID，默认最多 10000 个活动键，达到上限时拒绝新键。**计数仅属于当前中间件实例**，跨 isolate 或多进程的统一限流需要外部服务。
- `serverTiming()` 在 Server-Timing 中追加处理耗时，不包含响应传输。可用 `name` 区分不同中间件层级。

### 动态响应缓存

```dart
app.use(compress(), path: '/catalog');
app.use(etag(), path: '/catalog');
app.get('/catalog', (c) => c.json({'version': 1}));
```

先注册压缩，再注册 ETag，这样先对原文生成标签，再协商 gzip。`etag()` 只处理 GET/HEAD 的 200 内存响应，保留现有标签，不缓存业务结果，也不预读下载或 SSE。If-None-Match 弱匹配时返回无正文的 304。静态文件继续使用自身的缓存策略。

## SSE 与 WebSocket

```dart
app.get('/events', (c) {
  final events = Stream.periodic(const Duration(seconds: 1),
      (i) => ElSseEvent(id: '$i', event: 'tick', data: {'count': i}));
  return c.sse(events.take(10));
});

// 额外导入 package:el_server/websocket.dart
app.ws('/chat/:room', (c, socket) {
  socket.listen((message) => socket.add(message));
});
```

SSE 字符串按原文发送，其他数据编码为 JSON；可用 `retry: Duration(seconds: 3)` 设置重连间隔。用自建 StreamController 时在 onCancel 中回收定时器或订阅。

`ws` 注册一个 GET 端点，复用路由参数和中间件。只有最终响应仍要求升级时才握手；普通 HTTP 访问返回 400。
使用真实连接测试 WebSocket，`app.request()` 不提供底层套接字。服务关闭时会通知已升级的客户端离开。

## 静态资源

```dart
app.use(serveStatic('public', path: '/assets', cacheControl: 'public, max-age=3600'));
```

只处理 GET、HEAD。默认 Cache-Control 为 no-cache，允许保存但要求重新验证。
支持弱 ETag、Last-Modified 和 304；If-None-Match 优先于 If-Modified-Since。
GET 支持单段字节范围（如 `bytes=100-199`、`bytes=100-`、`bytes=-100`），命中返回 206，越界返回 416。
多段、格式不正确或 If-Range 校验失败时发送完整文件。If-Range 可使用精确匹配的 Last-Modified 日期，弱 ETag 不能用于强比较。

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
group 和 route 均为动态挂载。路由异常优先交给所属模块的 onError，未设置时逐级回退；404 可在子模块内用 notFound 单独处理。

## 请求

```dart
app.get('/search', (c) async {
  final q = c.queryParam('q', 'default'); // 查询参数（带默认值）
  final page = c.queryParam('page'); // 缺失时默认返回 HTTP 400
  final tags = c.queries('tag'); // ?tag=a&tag=b → ['a', 'b']，缺失返回空列表
  return c.json({'q': q, 'page': page, 'tags': tags});
});
```

- `c.req.json()` / `c.req.text()`：读取请求体（一次性）
- `c.method` / `c.path` / `c.query` / `c.headers`：请求信息
- `c.raw`：底层 `HttpRequest`（WebSocket 升级等）

### 字段转换与校验

`await c.req.json()` 返回 `Map<String, Object?>`，不改写字段值。只需导入 `package:el_server/el_server.dart`，
就能使用从 `el_dart` 导出的 `ElDartConvertExt`，按需转换 JSON、路径、查询参数或表单字段。

```dart
app.post('/users/:id', (c) async {
  final id = c.param('id').toIntOrNull();
  if (id == null || id <= 0) throw ElHttpException(400, '无效的用户 ID');

  final data = await c.req.json();
  final active = data['active'].toBoolOrNull();
  if (active == null) throw ElHttpException(400, '请提供有效的 active');

  final notify = c.query['notify'].toBoolOrNull() ?? false;
  return c.json({'id': id, 'active': active, 'notify': notify});
});
```

缺失、null 或无法转换时，以上转换方法返回 null，由业务决定是否接受默认值。转换不等同于严格校验，
例如数值 `1.9` 转整数会截断为 `1`；只接受 JSON 整数时用 `value is int`。
迁移旧代码时，避免将结果显式声明为 `Map<String, dynamic>`，否则字段会丢失扩展方法的静态解析。

数组和标量可用 `jsonOf<List<Object?>>()`、`jsonOf<int>()` 等读取，不隐式转换类型。
使用 `jsonOf<T>(serialize: ...)` 时，转换器返回 null 且 T 不可空则返回 400。
请求体只能读取一次，`json()` 和 `jsonOf<T>()` 二选一。

### 使用 el_validator 校验请求

需要一次报告多个字段错误时，可选装 [el_validator](packages/el_validator/README.md)。
在上面的 `hello_server` 工程执行 `dart pub add "el_validator@{path: ../el_server/packages/el_validator}"`，
再导入 `package:el_validator/el_validator.dart`。不要在 `validateJson` 之前另读请求体。

```dart
final member = v.object({
  'name': v.string().trim().min(2).max(20),
  'age': v.int().min(18).optional(),
  'email': v.string().email(),
});
app.post('/members', (c) async => c.json(await c.validateJson(member)));
```

校验失败默认返回 422 JSON。自定义 `onError` 时，请在兜底分支前处理
`if (error is ElValidationException) return error.toResponse();`。
可在[交互示例](http://127.0.0.1:8080/#validateJson)试用 JSON、路径、查询、表单、请求头五种来源。

### 使用 el_openapi 生成接口文档

在上面的工程中执行 `dart pub add "el_openapi@{path: ../el_server/packages/el_openapi}"`。
导入 `package:el_openapi/el_openapi.dart`，在启动服务前挂载：

```dart
ElOpenApi(title: '示例 API', version: '1.0.0').mount(app);
```

普通路由会自动列出方法、路径和路径参数。要把字段规则同时用于请求校验和文档，使用
[`ElOpenApi.operation`](packages/el_openapi/README.md)，不需要在处理器中再读请求体。
默认会公开路由表，生产环境请按需过滤路由并保护文档入口，或只做离线导出。

### 请求体限制

默认普通请求 1 MiB，multipart/form-data 10 MiB。按字节计，可在启动时修改：

```dart
final app = ElServer(maxBodySize: 2 << 20, maxMultipartSize: 16 << 20);
```

长度已知且超限时在分发前拒绝；未知长度在读取过程中逐块计数，超限立即停止。
限制适用于框架请求体（包括 c.req.body.read()），直接读取 c.raw 不经过该限制。
multipart 的 maxTotalSize 只会收紧上限，按完整请求计算，包含边界和头。
`multipart()` 仍返回完整的内存表单；大文件请使用 `multipartStream()`，两者按块检查单个文件的 maxFileSize，每个部分的头部上限为 16 KiB。

### 路由配置、流式上传与取消

```dart
app.post('/upload', (c) async {
  var bytes = 0;
  await for (final part in c.req.multipartStream(maxFileSize: 100 << 20)) {
    if (part.filename == null) continue;
    await for (final chunk in part.read()) {
      bytes += chunk.length;
    }
  }
  return c.json({'bytes': bytes});
}, options: const ElRouteOptions(
  maxBodySize: 101 << 20,
  requestTimeout: Duration(minutes: 2),
));
```

- 路由配置在前置中间件之前生效；未指定的项继承服务端配置。路由的 maxBodySize 替代当前请求适用的普通或 multipart 上限，包含分隔符和头。其他端点不受影响。
- 按顺序完整消费各部分，跳过的部分会自动排空。可用 `await part.text()` 解码小字段，或 `await part.saveTo(path)` 写入新文件。不要直接把客户端文件名当成落盘路径。单个文件失败会清理半成品；整个批次的回滚见 [调试台上传处理器](example/bin/main.dart)。
- `c.isCancelled` 可在异步操作后检查；`await c.cancelled` 仅在取消时完成，原因是 `ElCancelReason.timeout` 或 `disconnected`。正常完成不会触发。可用 `Future.any` 与业务任务竞速，并主动清理订阅或定时器。
- 超时响应仍为 503。断连依赖 dart:io 的读写信号：上传中断、响应流被取消时可以通知业务；处理器尚未读写时不保证立即发现断连。取消不会强制终止 Dart Future。

非法 UTF-8、JSON 语法错误或顶层类型不符默认返回 400，超限返回 413，媒体类型不符返回 415。
json() 接受 application/json、+json 及未指定 Content-Type 的请求。
自定义 onError 时请保留 ElHttpException 的状态码和响应头。

### 多值 Header 和 Cookie

ElHeaders 兼容 Map<String, String>，键名不区分大小写。下标读取首值、赋值覆盖；add 追加，getAll 读取全部值。
c.header 对 Set-Cookie 追加，对其他字段覆盖。Cookie 来自 dart:io。

```dart
app.get('/settings', (c) {
  final cookies = c.req.cookies;
  c.cookie(Cookie('theme', 'dark')..path = '/');
  c.cookie(Cookie('lang', 'zh')..path = '/');
  final response = c.json({'count': cookies.length});
  response.headers.add('Vary', 'Origin');
  return response;
});
```

签名 Cookie 使用独立的高熵密钥（至少 32 字节），不传递明文密钥给客户端：

```dart
final signer = ElCookieSigner(Platform.environment['COOKIE_SECRET']!);
app.get('/theme', (c) {
  final theme = signer.read(c.req, 'theme') ?? 'light';
  c.cookie(signer.sign('theme', theme)..httpOnly = true);
  return c.text(theme);
});
```

签名同时绑定名称和值，缺失、重名或校验失败时返回 null。签名不是加密，不提供过期校验或防重放；有效期和注销应由应用管理。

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

### 请求变量和异步上下文

使用同一个 `ElKey<T>` 实例在中间件与处理器间传值。名称只用于报错，同名键不会冲突。
旧版字符串 `set/get` 已移除。未写入的键读到 null；默认认证信息使用 `c.basicUsername`、`c.jwtPayload`，请求 ID 使用 `c.requestId`。

```dart
final visitor = ElKey<String>('visitor');
app.use(contextStorage());
app.use((c, next) {
  c.write(visitor, c.queryParam('name', 'Guest'));
  return next();
});
app.get('/hello', (c) => c.json({'name': c.read(visitor)}));
```

正常读写不需要 Zone。只有需要在业务函数内跨 `await` 读取 `ElContext.current` 时才注册
`contextStorage()`，并将它放在需要使用上下文的中间件之前。作用域截至下游返回响应，不延伸到 SSE 传输或 WebSocket 消息处理。
未启用、已结束或已超时时，`ElContext.maybeCurrent` 返回 null，`ElContext.current` 抛出 StateError。

### 应用资源与插件清理

```dart
final clientKey = ElKey<HttpClient>('http');
app.onStart((resources) {
  final client = HttpClient();
  resources.provide(clientKey, client, dispose: (value) => value.close());
});
app.get('/client', (c) {
  final client = c.resources.read(clientKey);
  return c.json({'idleTimeoutMs': client.idleTimeout.inMilliseconds});
});
```

- 在首次请求或启动前注册钩子。`serve()`、`request()`、`handle()` 自动初始化，也可以 `await app.start()` 预热。并发启动只执行一轮。
- `app.resources` 和 `c.resources` 指向当前应用实例的同一组资源，不跨 isolate。启动钩子按注册顺序执行，资源不可重复注册；缺失资源直接报错。
- `dispose` 绑定到资源；定时器、订阅等可用 `resources.onClose(...)` 单独登记。也可以用 `app.onClose(...)` 注册应用清理任务。正常关闭或启动失败时，已登记的任务逆序运行，单个任务失败不会跳过其余任务。
- `await app.close()` 会关闭所有监听器。逐个关闭时，最后一个监听器结束才释放资源。无端口测试建议在 `finally` 中调用 `await app.close()`。强制关闭不会中断已经运行的 Dart Future。

## 错误处理

业务层可以直接抛出 `throw ElHttpException(404, '用户不存在');`。默认返回指定的状态码和纯文本消息，其他异常默认返回 500。
自定义 onError 优先处理所有异常，原始堆栈可通过 `c.stackTrace` 获取。

```dart
app.notFound((c) => c.json({'error': 'not found'}, statusCode: 404));

app.onError((error, c) {
  if (error is ElHttpException) {
    return c.json({'error': error.message}, statusCode: error.statusCode, headers: error.headers);
  }
  return c.json({'error': 'Internal Server Error'}, statusCode: 500);
});
```

错误在中间件链内捕获，外层中间件的 after 阶段仍会执行（可在 `c.error` 中检查错误）。

## 独立路由与响应

迁移说明：ElRouter 现在是注册对象，原来的 add、match、allowedMethods 及 ElMatchResult 不再公开。
使用 get、post 等方法注册，通过 app.request() 测试，routes 查看路由表。
注册方法返回 ElRouter；需要继续调用 serve 或 request 时请保留 ElServer 变量或使用级联操作符。
同一模块可挂载到不同前缀。循环、重复挂载或任何端点冲突均抛出 StateError。

```dart
final api = ElRouter()
  ..use(auth)
  ..get('/users', (c) => c.json({'users': []}));

final app = ElServer()..route('/api/v1', api);
api.get('/roles', (c) => c.json([])); // 挂载后立即添加 GET /api/v1/roles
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

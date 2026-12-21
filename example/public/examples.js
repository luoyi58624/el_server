'use strict';

const $ = (selector, root = document) => root.querySelector(selector);
const number = i => String(i + 2).padStart(2, '0');
const json = body => ({method: 'POST', headers: {'Content-Type': 'application/json'}, body});
const loginOptions = json(JSON.stringify({username: 'admin', password: '123456'}));
const query = data => '?' + new URLSearchParams(data);
const segment = value => encodeURIComponent(value).replace(/^\.+$/, '');
const samples = [
  {
    id: 'hello', title: '第一个 HTTP 服务', path: '/hello',
    intro: '创建 ElServer，用 app.get 注册路由，再调用 serve 监听端口。浏览器请求 /hello 时，hello 函数通过 c.json 返回一条问候。',
  },
  {
    id: 'path', title: '路径参数', path: '/demo/users/:id',
    intro: '用 c.param 读取路径中的 ID。输入 7 或 42 查看用户，试试 99 和 abc，比较 404 与 400 的区别。',
    fields: [['id', '用户 ID', '42']],
    request: ({id}) => ['/demo/users/' + segment(id)],
  },
  {
    id: 'query', title: '查询参数', path: '/demo/search',
    intro: '从 c.query 取出关键词和页码。清空页码时使用默认值 1，输入 0 则返回参数错误。',
    fields: [['q', '关键词', 'Dart'], ['page', '页码', '2']],
    request: data => ['/demo/search' + query(data)],
  },
  {
    id: 'router', title: '子路由与分组', path: '/demo/v1/books/:isbn',
    intro: '先挂载 ElRouter，再向子路由添加图书分组。观察响应里的完整路径，看看两层前缀如何拼接。',
    fields: [['isbn', '图书 ISBN', '9780132350884']],
    request: ({isbn}) => ['/demo/v1/books/' + segment(isbn)],
  },
  {
    id: 'json', title: 'JSON 与类型转换', path: '/demo/orders', method: 'POST',
    intro: '提交一笔模拟订单。字符串会按业务规则转为整数和布尔值；删掉 paid 或提交错误的 JSON，观察 400 响应。',
    fields: [['body', '请求体 · application/json', '{\n  "count": "3",\n  "paid": "true"\n}', 'textarea']],
    request: ({body}) => ['/demo/orders', json(body)],
  },
  {
    id: 'form', title: '表单提交', path: '/demo/form', method: 'POST',
    intro: '用 URL 编码提交表单，服务端通过 formData() 读取字段。姓名不能为空，城市可留空。',
    fields: [['name', '姓名', '小林'], ['city', '城市', '杭州']],
    request: data => ['/demo/form', {method: 'POST', body: new URLSearchParams(data)}],
  },
  {
    id: 'upload', title: '文件上传', path: '/demo/upload', method: 'POST',
    intro: '通过 multipart 读取文件名、字节数和类型。单个文件限制 1 MiB，仅在内存中解析，不写入磁盘。',
    fields: [['file', '选择文件', '', 'file']],
  },
  {
    id: 'middleware', title: '洋葱中间件', path: '/demo/greet',
    intro: '用同一个 ElKey<String> 在中间件与路由间传递访客名。更换姓名再发送，切换到「响应头」查看 x-demo。',
    fields: [['name', '访客名', 'Dart']],
    request: data => ['/demo/greet' + query(data)],
  },
  {
    id: 'context', title: 'Zone 请求上下文', path: '/demo/context',
    intro: '切换语言。greeting() 不接收上下文参数，跨过 await 后依然可以通过 ElContext.current 读取本次请求的语言。',
    fields: [['lang', '语言', 'zh', ['zh', 'en']]],
    request: data => ['/demo/context' + query(data)],
  },
  {
    id: 'resources', title: '应用共享资源', path: '/demo/resources',
    intro: '连续发送请求，观察启动时注册的计数器累加。它由当前应用实例共享，与单次请求的变量或浏览器 Cookie 不同。',
  },
  {
    id: 'lifecycle', title: '插件启动与清理', path: '/demo/lifecycle',
    intro: '在独立的无端口应用中模拟插件启动，比较正常关闭与失败回滚的清理顺序。不会关闭当前演示服务。',
    fields: [['mode', '启动方式', '正常启动', ['正常启动', '模拟失败']]],
    request: data => ['/demo/lifecycle' + query(data)],
  },
  {
    id: 'headers', title: '请求头与响应头', path: '/demo/headers',
    intro: '将自定义请求头 X-Tag 回写到 X-Reply。输入英文标签并检查响应头，留空则不发送 X-Tag。',
    fields: [['tag', 'X-Tag', 'playground']],
    request: ({tag}) => ['/demo/headers', {headers: tag ? {'X-Tag': tag} : {}}],
  },
  {
    id: 'cookies', title: 'Cookie 计数', path: '/demo/cookie',
    intro: '连续发送请求，观察 visits 递增。计数保存在当前浏览器的会话 Cookie 中，作用范围仅限本接口。',
  },
  {
    id: 'jwt', title: 'JWT 鉴权', path: '/demo/me',
    intro: '带令牌时先用演示账号请求 /api/login，再以 Bearer 访问受保护的路由。不带令牌时会收到 401。',
    fields: [['mode', 'Authorization', '携带令牌', ['携带令牌', '不带令牌']]],
  },
  {
    id: 'errors', title: '异常处理', path: '/demo/check',
    intro: '子路由用 onError 将业务异常转成 JSON。先提交错误的邀请码，再改为 dart 试试。',
    fields: [['code', '邀请码', 'hello']],
    request: data => ['/demo/check' + query(data)],
  },
  {
    id: 'range', title: '静态文件与范围请求', path: '/demo/files/hello.txt',
    intro: '按字节获取文件片段。查看 206 响应的 Content-Range，清空 Range 获取全文，越界则返回 416。',
    fields: [['range', 'Range', 'bytes=0-15']],
    request: ({range}) => ['/demo/files/hello.txt', {headers: range ? {Range: range} : {}}],
  },
  {
    id: 'stream', title: 'SSE 流式响应', path: '/demo/stream',
    intro: '以 text/event-stream 发送 4 条事件，每隔 400 毫秒推送一条。响应体随数据到达逐行更新。',
  },
  {
    id: 'storage', title: '本地持久化', path: '/demo/note', method: 'POST',
    intro: '用 el_storage 保存一条演示便签。修改后再次提交，可看到上次保存的值。数据在本机明文存储，请勿输入隐私信息。',
    fields: [['text', '共享便签', 'Hello, el_server!']],
    request: data => ['/demo/note', json(JSON.stringify(data))],
  },
  {
    id: 'csrf', title: 'CSRF 来源校验', path: '/demo/csrf', method: 'POST',
    intro: '浏览器自动发送 Origin。此 POST 只允许同源请求，缺失 Origin 时校验 Referer，两者都没有则返回 403。',
    request: () => ['/demo/csrf', {method: 'POST'}],
  },
  {
    id: 'signed', title: '签名 Cookie', path: '/demo/signed',
    intro: '连续发送两次。第一次设置签名 Cookie，第二次 verified 为 true。清除或修改 Cookie 后计数重新开始。',
  },
  {
    id: 'etag', title: '动态 ETag', path: '/demo/etag',
    intro: '复制响应头中的 ETag（含引号）填入 If-None-Match，再次发送得到 304。修改版本后得到 200 和新标签。',
    fields: [['v', '版本', '1'], ['tag', 'If-None-Match', '']],
    request: ({v, tag}) => ['/demo/etag' + query({v}), {headers: tag ? {'If-None-Match': tag} : {}}],
  },
  {
    id: 'ip', title: 'IP 与 CIDR 访问控制', path: '/demo/ip',
    intro: '只允许 IPv4 回环网段和 IPv6 本机地址。服务端读取真实连接或可信代理解析出的 IP。',
  },
  {
    id: 'limit', title: '固定窗口限流', path: '/demo/limit',
    intro: '10 秒内连续发送 4 次。第四次返回 429，在响应头查看 Retry-After。计数仅属于当前中间件实例，不跨 Isolate 或服务器共享。',
  },
  {
    id: 'timing', title: 'Server-Timing 耗时', path: '/demo/timing',
    intro: '模拟 30 毫秒业务处理。对比响应头 Server-Timing 的耗时与浏览器测得的总耗时。',
  },
  {
    id: 'uploadStream', title: '分块读取上传', path: '/demo/upload-stream', method: 'POST',
    intro: '选择不超过 1 MiB 的文件，按块统计字节数，不保存到磁盘。实际块数取决于网络与数据大小。',
    fields: [['file', '选择文件', '', 'file']],
  },
  {
    id: 'policy', title: '路由请求体限制', path: '/demo/policy', method: 'POST',
    intro: '仅这个端点限制 12 字节。默认四个汉字刚好 12 字节，再增加一个字符会收到 413。',
    fields: [['text', '文本', '你好世界']],
    request: ({text}) => ['/demo/policy', {method:'POST', body:text}],
  },
  {
    id: 'cancellation', title: '超时与取消通知', path: '/demo/cancellation',
    intro: '路由时限 200 毫秒。选择超时，服务端发送 503，业务收到通知后主动取消定时器。通知不会强制停止已运行的 Future。',
    fields: [['mode', '处理方式', '正常', ['正常', '超时']]],
    request: data => ['/demo/cancellation' + query(data)],
  },
  {
    id: 'validateJson', title: '校验 JSON 与嵌套字段', path: '/demo/validate/member', method: 'POST',
    intro: '使用 el_validator 校验用户资料。把年龄改成 17，再填错第二个邮箱，查看 422 中的多个错误和字段路径。年龄可省略，但不能填 null。',
    fields: [['body', '用户资料 · application/json', JSON.stringify({name: '  小林  ', age: 20, emails: ['a@example.com', 'b@example.com']}, null, 2), 'textarea']],
    request: ({body}) => ['/demo/validate/member', json(body)],
  },
  {
    id: 'validateQuery', title: '路径与查询参数校验', path: '/demo/validate/users/:id',
    intro: '将查询参数转换成 Dart Record，用 p.page 和 p.size 计算偏移量。把 ID 改成字母或将每页条数改为 51，比较错误来源。',
    fields: [['id', '用户 ID', '42'], ['page', '页码', '2'], ['size', '每页条数', '10']],
    request: ({id, page, size}) => ['/demo/validate/users/' + segment(id) + query({page, size})],
  },
  {
    id: 'validateForm', title: '表单与请求头校验', path: '/demo/validate/preferences', method: 'POST',
    intro: '先校验 X-Client 请求头，再校验表单。客户端只允许 web 或 app，通知开关会从文本转换为布尔值。试试把开关改成 yes。',
    fields: [['client', 'X-Client', 'web'], ['nickname', '昵称', '小林'], ['notify', '通知开关', 'false']],
    request: ({client, ...data}) => ['/demo/validate/preferences', {method: 'POST', headers: {'X-Client': client}, body: new URLSearchParams(data)}],
  },
  {
    id: 'openApi', title: 'OpenAPI 与 Swagger UI', path: '/openapi.json',
    intro: '发送请求查看 OpenAPI 3.1 文档，或打开 Swagger UI，在查询商品接口中点 Try it out，填写 id 为 42，detail 选 true，再点 Execute。',
  },
  {
    id: 'openApiBody', title: '共享校验规则与接口文档', path: '/demo/catalog', method: 'POST',
    intro: '商品规则只写一次，同时用于请求校验、请求体文档与响应说明。将价格改成负数，查看 422 错误，再对照 Swagger UI 中的 minimum。',
    fields: [['body', '商品 · application/json', JSON.stringify({name: '咖啡', price: 18}, null, 2), 'textarea']],
    request: ({body}) => ['/demo/catalog', json(body)],
  },
];

// 仅给匹配的词元上色，源码和服务端响应始终以纯文本插入。
function highlight(node, text, jsonMode = false) {
  const tokens = /'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|\b(?:final|const|if|return|async|await|throw|null|true|false|new|for|of)\b|\b\d+\b|\b[a-zA-Z]\w*(?=\()/g;
  let start = 0;
  for (const match of text.matchAll(tokens)) {
    node.append(text.slice(start, match.index));
    const span = document.createElement('span');
    const token = span.textContent = match[0];
    const next = text[match.index + token.length];
    if (/^['"]/.test(token)) span.className = jsonMode && next === ':' ? 'word' : 'literal';
    else span.className = /^\d/.test(token) ? 'digit' : next === '(' ? 'word' : 'keyword';
    node.append(span);
    start = match.index + token.length;
  }
  node.append(text.slice(start));
}

function addField(parent, [name, label, value, type]) {
  const field = document.createElement('label');
  field.textContent = label;
  const input = document.createElement(Array.isArray(type) ? 'select' : type === 'textarea' ? type : 'input');
  input.name = name;
  if (Array.isArray(type)) {
    for (const item of type) input.add(new Option(item, item, value === item));
  } else if (type === 'file') input.type = type;
  else {
    input.defaultValue = value;
    input.spellcheck = false;
    if (name === 'text') input.maxLength = 120;
  }
  field.append(input);
  parent.append(field);
}

// 代码预览和请求共用参数。这里不访问网络，不读取文件内容，也不申请令牌。
function requestFor(example, form) {
  const fields = new FormData(form);
  const data = Object.fromEntries(fields);
  const [url, options = {}] = example.request ? example.request(data) : [example.path];
  if (example.id === 'upload' || example.id === 'uploadStream') {
    options.method = 'POST';
    options.body = fields;
  }
  return {url, options, login: example.id === 'jwt' && data.mode === '携带令牌'};
}

// 字段只编码为 JS 字面量，不执行生成的代码。保留无效 JSON 以复现 400。
function literal(value) {
  return JSON.stringify(value).replaceAll('<', '\\u003c');
}

function bodySource(body) {
  if (body instanceof URLSearchParams) {
    return 'new URLSearchParams(' + literal(Object.fromEntries(body)) + ')';
  }
  if (body instanceof FormData) return 'form';
  try {
    const value = JSON.parse(body);
    // 数字精度、重复键等可能导致重新编码改变请求，遇到这类输入直接展示原文。
    if ((JSON.stringify(value) === body || JSON.stringify(value, null, 2) === body)
        && !body.includes('"__proto__"')) {
      return 'JSON.stringify(' + literal(value) + ')';
    }
  } catch {
    // 无效 JSON 也可以作为原始请求体发送。
  }
  return literal(body);
}

function fetchCall(url, options, login = false) {
  const args = [];
  if (options.method) args.push('method: ' + literal(options.method));
  if (login) args.push("headers: {Authorization: 'Bearer ' + token}");
  else if (options.headers && Object.keys(options.headers).length) {
    args.push('headers: ' + literal(options.headers));
  }
  if (options.body !== undefined) args.push('body: ' + bodySource(options.body));
  const config = args.length ? ', {\n  ' + args.join(',\n  ') + '\n}' : '';
  return 'await fetch(' + literal(url) + config + ')';
}

function fetchSource(example, form) {
  const {url, options, login} = requestFor(example, form);
  const lines = [];
  if (login) lines.push(
    'const login = ' + fetchCall('/api/login', loginOptions) + ';',
    "if (!login.ok) throw new Error('登录失败：' + login.status);",
    'const {token} = await login.json();', ''
  );
  if (options.body instanceof FormData) lines.push(
    "const input = document.querySelector('#" + example.id + " input[type=file]');",
    "if (!input.files.length) throw new Error('请先选择文件');",
    "if (input.files[0].size > 2 ** 20) throw new Error('文件超过 1 MiB');",
    'const form = new FormData();',
    "form.set('file', input.files[0]);", ''
  );
  lines.push('const response = ' + fetchCall(url, options, login) + ';');
  if (example.id === 'hello') {
    lines.push(
      "if (!response.ok) throw new Error('HTTP ' + response.status);",
      'const data = await response.json();',
      'console.log(data.message);'
    );
  } else if (example.id === 'stream') {
    lines.push(
      'if (!response.ok) throw new Error(await response.text());',
      'const stream = response.body.pipeThrough(new TextDecoderStream());',
      'for await (const chunk of stream) {',
      '  console.log(chunk);',
      '}'
    );
  } else {
    if (['headers', 'middleware', 'range', 'etag', 'limit', 'timing'].includes(example.id)) {
      lines.push('console.log(Object.fromEntries(response.headers));');
    }
    lines.push(
      "const type = response.headers.get('content-type') || '';",
      "const data = response.status !== 304 && type.includes('application/json')",
      '  ? await response.json()',
      '  : await response.text();',
      'console.log(response.status, data);'
    );
  }
  return lines.join('\n');
}

function setupDemo(form, example) {
  const tabs = [...form.querySelectorAll('.tabs button')];
  const status = $('.status', form), duration = $('.duration', form);
  const out = $('.out', form), send = $('.send', form);
  let body, headers, active = 0, controller;
  function display(tab) {
    active = tab;
    tabs.forEach((button, i) => button.setAttribute('aria-pressed', i === tab));
    const text = tab === 0 ? body : headers;
    out.classList.toggle('filled', text != null);
    out.textContent = text ?? '发送请求后，结果会显示在这里';
    if (tab === 0 && text) {
      let value;
      try { value = JSON.parse(text); } catch { return; }
      out.replaceChildren();
      highlight(out, JSON.stringify(value, null, 2), true);
    }
  }
  for (const field of example.fields || []) addField($('.fields', form), field);
  tabs.forEach((button, i) => button.onclick = () => display(i));
  function clear() {
    status.title = status.textContent = duration.textContent = '';
    status.classList.remove('bad');
    headers = body = undefined;
    display(0);
  }
  form.onreset = () => {
    controller?.abort();
    send.disabled = false;
    clear();
  };
  form.onsubmit = async event => {
    event.preventDefault();
    if (send.disabled) return;
    clear();
    controller = new AbortController();
    const current = controller;
    const {signal} = current;
    const timeout = setTimeout(() => current.abort('timeout'), 12000);
    send.disabled = true;
    status.textContent = '请求中';
    try {
      const {url, options, login} = requestFor(example, form);
      if (login) {
        const auth = await fetch('/api/login', {...loginOptions, signal});
        if (!auth.ok) throw Error('演示账号登录失败：' + auth.status);
        const {token} = await auth.json();
        options.headers = {Authorization: 'Bearer ' + token};
      }
      if (options.body instanceof FormData) {
        const file = options.body.get('file');
        if (!file.name) throw Error('请先选择一个文件');
        if (file.size > 2 ** 20) throw Error('文件超过 1 MiB，请选择更小的文件');
      }
      if (signal.aborted) throw Error('请求已取消');
      const start = performance.now();
      const response = await fetch(url, {...options, signal, cache:'no-store'});
      const reason = response.statusText.startsWith('Status ') ? '' : response.statusText;
      status.textContent = (response.status + ' ' + reason).trim();
      status.title = status.textContent;
      status.classList.toggle('bad', !response.ok && response.status !== 304);
      headers = [...response.headers].map(([k,v]) => k + ': ' + v).join('\n');
      if (example.id === 'stream' && response.ok) {
        body = '';
        const stream = response.body.pipeThrough(new TextDecoderStream());
        for await (const chunk of stream) {
          if (signal.aborted) return;
          body += chunk;
          display(active);
        }
      } else {
        const text = await response.text();
        if (signal.aborted) return;
        body = text || '（空响应）';
      }
      duration.textContent = Math.round(performance.now() - start) + ' ms';
      display(active);
    } catch (err) {
      if (signal.aborted && signal.reason !== 'timeout') return;
      status.textContent = '未完成';
      status.classList.add('bad');
      body = signal.aborted ? '请求超时，请重试' : err.message;
      display(0);
    } finally {
      clearTimeout(timeout);
      if (signal === controller.signal) send.disabled = false;
    }
  };
}

// 补上独立运行所需的导入和初始化，处理器直接来自正在运行的 Dart 源码。
function standalone(id, source) {
  const lines = ["import 'dart:io';", "import 'package:el_server/el_server.dart';"];
  if (id === 'cancellation') lines.unshift("import 'dart:async';");
  if (id === 'jwt') lines.push("import 'package:el_server/auth.dart';");
  if (id === 'range') lines.push("import 'package:el_server/static.dart';");
  if (id === 'storage') lines.push("import 'package:el_storage/el_storage.dart';");
  if (id.startsWith('validate')) lines.push("import 'package:el_validator/el_validator.dart';");
  if (id.startsWith('openApi')) {
    lines.push("import 'package:el_openapi/el_openapi.dart';", "import 'package:el_validator/el_validator.dart';");
    if (id === 'openApiBody') source += "\nElOpenApi(title: '商品 API', version: '1.0.0').mount(app);";
  }
  lines.push('', 'Future<void> main() async {', '  final app = ElServer();');
  if (id === 'jwt') lines.push(
    "  // 仅用于本机演示。复制终端输出作为 Authorization 请求头。",
    "  const jwtSecret = 'local-demo-secret-not-for-production';",
    "  final token = ElJwt(jwtSecret).sign({'username': 'admin'},",
    "      expiresIn: const Duration(minutes: 5));",
    "  print('Bearer $token');"
  );
  if (id === 'range') lines.push('  // 在运行目录准备 public/hello.txt');
  if (id === 'storage') lines.push(
    "  final group = ElStorageGroup(key: 'el_server_example_v1');",
    "  final store = await group.open('playground', debounceTime: 0);"
  );
  lines.push('', ...source.split('\n').map(line => '  ' + line), '',
    '  await app.serve(host: InternetAddress.loopbackIPv4, port: 8081);', '}');
  return lines.join('\n');
}

// 复制当前可见内容；浏览器未授予剪贴板权限时保留手动选择。
function bindCopy(button, getNode, getText = () => getNode().textContent) {
  const label = $('span', button);
  const original = label.textContent;
  button.onclick = async () => {
    try {
      await navigator.clipboard.writeText(getText());
      label.textContent = '已复制';
    } catch {
      window.getSelection().selectAllChildren(getNode());
      label.textContent = '请手动复制';
    }
    setTimeout(() => label.textContent = original, 1600);
  };
}

const installTabs = document.querySelectorAll('.install [aria-controls]');
for (const tab of installTabs) {
  tab.onclick = () => {
    for (const item of installTabs) {
      item.setAttribute('aria-pressed', item === tab);
      document.getElementById(item.getAttribute('aria-controls')).hidden = item !== tab;
    }
  };
}
bindCopy($('.install .copy'), () => $('.install div:not([hidden]) pre code'));

function addExample(example, i, source) {
  const section = $('#sample').content.firstElementChild.cloneNode(true);
  section.id = example.id;
  const anchor = $('.number', section);
  anchor.href = '#' + example.id;
  anchor.textContent = number(i);
  $('h2', section).textContent = example.title;
  $('.description', section).textContent = example.intro;
  if (example.id.startsWith('openApi')) {
    const link = document.createElement('a');
    link.href = '/docs';
    link.target = '_blank';
    link.rel = 'noopener';
    link.textContent = '打开 Swagger UI ↗';
    $('.description', section).append(' ', link);
  }
  const method = $('.endpoint b', section);
  method.textContent = example.method || 'GET';
  method.classList.toggle('post', example.method === 'POST');
  $('.endpoint span', section).textContent = example.path;
  const code = $('code', $('.editor', section));
  const form = $('.demo', section);
  setupDemo(form, example);
  const full = $('.full', section);
  const dartTab = $('.dart', section), fetchTab = $('.fetch', section);
  let shown, frontend = false, complete = false;
  function showSource() {
    dartTab.setAttribute('aria-pressed', !frontend);
    fetchTab.setAttribute('aria-pressed', frontend);
    $('.fetch-hint', section).hidden = !frontend;
    full.hidden = frontend || example.id === 'hello';
    full.setAttribute('aria-pressed', complete);
    full.textContent = complete ? '仅看片段' : '完整示例';
    shown = frontend ? fetchSource(example, form) : complete ? standalone(example.id, source) : source;
    code.replaceChildren();
    for (const line of shown.split('\n')) {
      const row = document.createElement('span');
      row.className = 'line';
      highlight(row, line || ' ');
      code.append(row);
    }
  }
  if (example.id === 'hello') {
    section.append($('#run-hello').content.cloneNode(true));
    bindCopy($('.command .copy', section), () => $('.command code', section));
  }
  dartTab.onclick = () => { frontend = false; showSource(); };
  fetchTab.onclick = () => { frontend = true; showSource(); };
  full.onclick = () => { complete = !complete; showSource(); };
  form.addEventListener('input', () => { if (frontend) showSource(); });
  // reset 事件先于控件恢复默认值，下一轮再读取表单。
  form.addEventListener('reset', () => setTimeout(() => { if (frontend) showSource(); }, 0));
  bindCopy($('.editor .copy', section), () => code, () => shown);
  showSource();
  $('#examples').append(section);
  const link = document.createElement('a');
  link.href = anchor.href;
  const index = document.createElement('small');
  index.textContent = number(i);
  link.append(index, example.title);
  $('nav').append(link);
}

function trackSections() {
  const links = [...document.querySelectorAll('nav a')];
  const sections = [...document.querySelectorAll('main section')];
  let last = -1;
  function update() {
    let index = 0;
    const atEnd = scrollY + innerHeight >= document.documentElement.scrollHeight - 3;
    sections.forEach((section, i) => {
      if (atEnd || section.getBoundingClientRect().top < 140) index = i;
    });
    if (last === index) return;
    links[last]?.removeAttribute('aria-current');
    links[index].setAttribute('aria-current', 'location');
    last = index;
    const toc = $('#index'), item = links[index];
    if (item.offsetTop < toc.scrollTop || item.offsetTop + item.offsetHeight > toc.scrollTop + toc.clientHeight) {
      toc.scrollTop = item.offsetTop - toc.clientHeight / 2;
    }
  }
  window.addEventListener('scroll', update, {passive:true});
  window.addEventListener('resize', update);
  sections.find(s => '#' + s.id === location.hash)?.scrollIntoView();
  update();
}

function toggleMenu(open) {
  $('#index').classList.toggle('open', open);
  $('#menu').setAttribute('aria-expanded', open);
}
$('#menu').onclick = () => toggleMenu(!$('#index').classList.contains('open'));
document.addEventListener('click', e => {
  if (!e.target.closest('#menu')) toggleMenu(false);
});
document.addEventListener('keydown', e => {
  if (e.key === 'Escape') toggleMenu(false);
});
function theme(dark) {
  document.documentElement.classList.toggle('dark', dark);
  $('#theme use').setAttribute('href', dark ? '#sun' : '#moon');
}
theme(localStorage.getItem('el-theme') === 'dark');
$('#theme').onclick = () => {
  const dark = !document.documentElement.classList.contains('dark');
  theme(dark);
  localStorage.setItem('el-theme', dark ? 'dark' : 'light');
};

async function init() {
  const container = $('#examples'), connection = $('#connection');
  try {
    const response = await fetch('/demo/examples');
    if (!response.ok) throw Error('HTTP ' + response.status);
    const snippets = await response.json();
    container.replaceChildren();
    // 开发中静态文件会先于 Dart 进程更新，避免缺少新片段导致整页渲染失败。
    const available = samples.filter(example => typeof snippets[example.id] === 'string');
    available.forEach((example, i) => addExample(example, i, snippets[example.id]));
    trackSections();
    connection.textContent = available.length === samples.length ? '服务已连接' : '重启服务查看新示例';
    connection.classList.add('online');
    $('#hello form').requestSubmit();
  } catch (err) {
    connection.textContent = '连接失败';
    container.textContent = '无法加载示例，请在 example 目录运行 dart run bin/main.dart 并通过本地服务访问。' + err.message;
  } finally {
    container.setAttribute('aria-busy', 'false');
  }
}
init();

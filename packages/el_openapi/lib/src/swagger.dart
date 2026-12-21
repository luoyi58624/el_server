part of '../el_openapi.dart';

/// 动态值只写入经过转义的 HTML 文本和属性，不直接拼进 JavaScript。
String _swaggerHtml(String title, String jsonPath, String assets) {
  final base = assets.endsWith('/') ? assets.substring(0, assets.length - 1) : assets;
  final uri = Uri.tryParse(base);
  if (uri == null ||
      uri.hasQuery ||
      uri.hasFragment ||
      base.contains('\\') ||
      !(base.startsWith('/') && !base.startsWith('//') || uri.scheme == 'https' && uri.host.isNotEmpty)) {
    throw ArgumentError.value(assets, 'assets', '请使用 HTTPS 地址或站内绝对路径');
  }
  const escape = HtmlEscape(HtmlEscapeMode.attribute);
  final path = escape.convert(base);
  return '''<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${escape.convert(title)}</title>
  <link rel="stylesheet" href="$path/swagger-ui.css">
</head>
<body>
  <div id="swagger-ui"><a id="spec" href="${escape.convert(jsonPath)}">OpenAPI JSON</a></div>
  <script src="$path/swagger-ui-bundle.js"></script>
  <script>
    SwaggerUIBundle({
      dom_id: '#swagger-ui',
      url: document.getElementById('spec').getAttribute('href'),
      validatorUrl: null,
      queryConfigEnabled: false,
      deepLinking: true
    });
  </script>
</body>
</html>''';
}

part of '../el_openapi.dart';

/// 动态值只写入经过转义的 HTML 文本和属性，不直接拼进 JavaScript。
String _scalarHtml(String title, String jsonPath, String assets) {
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
  <link rel="icon" href="data:,">
  <title>${escape.convert(title)}</title>
  <style>
    body { margin: 0; }
    #fallback { margin: 12vh auto; padding: 24px; text-align: center; font: 15px system-ui, sans-serif; }
    #fallback a { color: #4263eb; }
  </style>
</head>
<body>
  <div id="fallback"><a id="spec" href="${escape.convert(jsonPath)}">查看 OpenAPI JSON</a></div>
  <div id="reference"></div>
  <script src="$path/standalone.js"></script>
  <script>
    if (window.Scalar) {
      Scalar.createApiReference('#reference', {
        url: document.getElementById('spec').getAttribute('href'),
        layout: 'modern',
        showDeveloperTools: 'never',
        defaultHttpClient: { targetKey: 'js', clientKey: 'fetch' },
        hideClientButton: true,
        agent: { disabled: true },
        withDefaultFonts: false,
        telemetry: false,
        customCss: `
          .scalar-app {
            --scalar-font: system-ui, "PingFang SC", "Microsoft YaHei", sans-serif;
            --scalar-font-code: "SFMono-Regular", Consolas, monospace;
          }
          .light-mode { --scalar-color-accent: #3659da; --scalar-background-accent: #eef2ff; }
          .dark-mode { --scalar-color-accent: #94afff; --scalar-background-accent: #222d4c; }
          .scalar-app .section { padding-block: clamp(24px, 3vw, 48px); }
          .scalar-app .scalar-reference-intro-clients { display: none; }
          .scalar-app .introduction-section h1 { font-size: 32px; letter-spacing: -.03em; }
          .scalar-app .show-api-client-button { background: var(--scalar-color-accent); color: var(--scalar-background-1); border-radius: 7px; }
          .light-mode .scalar-app {
            --scalar-background-2: #f6f8fc;
            --scalar-color-1: #19233b;
            --scalar-color-2: #4b5c79;
            --scalar-border-color: #e2e7f0;
            --scalar-sidebar-background-1: #f6f8fc;
            --scalar-sidebar-item-active-background: #e7edff;
            --scalar-sidebar-item-active-color: #284ac9;
          }
          .scalar-app .section-header-label { font-weight: 650; }
          .scalar-app .tag-section-container .section { padding-block: 24px; }
        `
      });
      document.getElementById('fallback').remove();
    }
  </script>
</body>
</html>''';
}

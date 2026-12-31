import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:html/parser.dart' as html;
import '../../data/models/app_config.dart';
import 'mcp/mcp_hub.dart';
import 'web_search.dart';

typedef SearchRunner = Future<WebResult> Function(String query);
typedef SearchFetch =
    Future<String> Function(
      Uri uri,
      Map<String, String> headers,
      Map<String, Object>? body,
      bool page,
    );
typedef ArchiveLookup =
    Future<WebResult?> Function(String mode, String name, String note);

const keyedSearchProviders = [
  'Tavily',
  'Brave',
  'Exa',
  'Serper',
  'Jina Search',
  'SerpApi',
];
const searchProviders = [
  ...keyedSearchProviders,
  'SearXNG',
  '原生',
  'MCP',
  'DuckDuckGo',
];

extension SearchSettings on AppConfig {
  String option(String key, [String fallback = '']) =>
      fields['search.$key'] ?? fallback;
  int limit(String key, int fallback, int max) =>
      (int.tryParse(option(key)) ?? fallback).clamp(1, max);
  String searchKey(String name) => secrets['search.$name']?.trim() ?? '';
  List<String> get searchOrder => {
    ...option('order').split(',').where(searchProviders.contains),
    ...searchProviders,
  }.toList();
  List<String> get usableSearch {
    if (!webSearch) return [];
    final mode = option('mode', '自动');
    return searchOrder.where((name) {
      if (mode == '独立' && ['原生', 'MCP'].contains(name)) return false;
      if ((mode == '原生' || mode == 'MCP') && name != mode) return false;
      return switch (name) {
        '原生' => webSearchChain(this).isNotEmpty,
        'SearXNG' => option('url').trim().isNotEmpty,
        'MCP' => option('mcp').trim().isNotEmpty,
        'DuckDuckGo' => option('ddg') == 'on',
        _ => searchKey(name).isNotEmpty,
      };
    }).toList();
  }
}

class SearchProblem implements Exception {
  const SearchProblem(this.message);
  final String message;
}

bool publicAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return false;
  if (b.length == 16) {
    return b[0] & 0xe0 == 0x20 &&
        !(b[0] == 0x20 &&
            b[1] == 1 &&
            (b[2] == 0 || b[2] == 0x0d && b[3] == 0xb8)) &&
        !(b[0] == 0x20 && b[1] == 2);
  }
  return ![0, 10, 127].contains(b[0]) &&
      b[0] < 224 &&
      !(b[0] == 100 && b[1] >= 64 && b[1] < 128) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && [0, 168].contains(b[1])) &&
      !(b[0] == 198 && [18, 19].contains(b[1]));
}

bool webUri(Uri u) =>
    u.scheme == 'https' &&
    u.port == 443 &&
    u.host.isNotEmpty &&
    u.userInfo.isEmpty &&
    !RegExp(
      r'(^|\.)(localhost|local|lan|internal|home|arpa)\.?$',
      caseSensitive: false,
    ).hasMatch(u.host) &&
    !u.queryParameters.keys.any(
      (k) => RegExp(
        r'^(token|api[-_]?key|secret|password|access_token|signature)$',
        caseSensitive: false,
      ).hasMatch(k),
    ) &&
    u.host.contains(RegExp(r'[.:]')) &&
    (InternetAddress.tryParse(u.host) == null ||
        publicAddress(InternetAddress.tryParse(u.host)!));

bool fakeDnsAnswers(Uri uri, List<InternetAddress> ips) =>
    webUri(uri) &&
    InternetAddress.tryParse(uri.host) == null &&
    RegExp(r'^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$').hasMatch(uri.host) &&
    ips.isNotEmpty &&
    ips.every((ip) {
      final b = ip.rawAddress;
      return b.length == 4 && b[0] == 198 && (b[1] == 18 || b[1] == 19);
    });

Future<String> fetchSearch(
  Uri uri,
  Map<String, String> headers,
  Map<String, Object>? body,
  bool page, {
  bool allowFakeIp = false,
}) async {
  final client = HttpClient()
    ..userAgent = 'ComfyUIWorkbench/2.5 (interactive web lookup)'
    ..connectionTimeout = const Duration(seconds: 8);
  Future<String> read() async {
    if (page) {
      if (!webUri(uri)) throw const SearchProblem('仅支持公开 HTTPS 网页');
      final ips = await InternetAddress.lookup(uri.host);
      if (ips.isEmpty) throw const SearchProblem('无法解析域名');
      if (!ips.every(publicAddress)) {
        if (!fakeDnsAnswers(uri, ips)) throw const SearchProblem('禁止访问内部地址');
        if (!allowFakeIp) {
          throw const SearchProblem('域名返回保留地址。如使用可信代理，请开启 Fake-IP 兼容。');
        }
      }
      final ip = ips.firstWhere(
        (i) => i.type == InternetAddressType.IPv4,
        orElse: () => ips.first,
      );
      client.findProxy = (_) => 'DIRECT';
      // A custom HttpClient connector must also perform TLS. Pin the checked
      // address, while verifying the certificate against the original hostname.
      client.connectionFactory = (url, host, port) async {
        final pending = await Socket.startConnect(ip, 443);
        final tls = pending.socket.then(
          (socket) => SecureSocket.secure(socket, host: uri.host),
        );
        return ConnectionTask.fromSocket(tls, pending.cancel);
      };
    }
    final req = await client.openUrl(body == null ? 'GET' : 'POST', uri);
    req.followRedirects = false;
    headers.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    if (res.statusCode == 202 && uri.host == 'html.duckduckgo.com') {
      throw const SearchProblem('HTTP 202，未取得搜索结果，请更换引擎');
    }
    if (res.statusCode != 200) throw SearchProblem('HTTP ${res.statusCode}');
    if (page &&
        ![
          'text/plain',
          'text/html',
          'application/xhtml+xml',
        ].contains(res.headers.contentType?.mimeType)) {
      throw const SearchProblem('仅支持文字网页');
    }
    final bytes = <int>[];
    await for (final piece in res) {
      if (bytes.length + piece.length > 2000000) {
        throw const SearchProblem('响应过大');
      }
      bytes.addAll(piece);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  try {
    return await read().timeout(const Duration(seconds: 18));
  } finally {
    client.close(force: true);
  }
}

String plainWebText(String input, int cap) {
  final doc = html.parse(input);
  for (final node in doc.querySelectorAll(
    'script,style,nav,footer,aside,form,noscript,iframe,svg,template,[hidden]',
  )) {
    node.remove();
  }
  final text =
      (doc.querySelector('article,main') ?? doc.body)?.text
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim() ??
      '';
  return text.length > cap ? text.substring(0, cap) : text;
}

Future<WebResult> runSearchMcp(McpHub hub, String tool, String query) async {
  if (!hub.tools.any((e) => e.name == tool)) await hub.refresh();
  final match = hub.tools
      .where((e) => e.name == tool && e.name.toLowerCase().contains('search'))
      .firstOrNull;
  final fields = match?.schema['properties'];
  if (fields is! Map ||
      (!fields.containsKey('query') && !fields.containsKey('q'))) {
    return (text: '请选择有 query 或 q 参数的搜索工具', failed: true);
  }
  final result = await hub.call((
    tool: tool,
    args: {(fields.containsKey('query') ? 'query' : 'q'): query},
    problem: null,
  ));
  return (
    text: result.failed ? '搜索工具调用失败' : result.text,
    failed: result.failed,
  );
}

class IndependentSearch {
  IndependentSearch({this.fetch = fetchSearch});
  final SearchFetch fetch;
  final _cache = <String, ({DateTime at, String text})>{};
  AppConfig? _last;
  void clear() {
    _cache.clear();
    _last = null;
  }

  Future<WebResult> run(
    AppConfig cfg,
    String raw, {
    SearchRunner? native,
    SearchRunner? mcp,
    ArchiveLookup? archive,
    bool test = false,
  }) async {
    const fail = (text: '请在 API 管理 → 联网搜索中启用并配置搜索服务。', failed: true);
    if (!cfg.webSearch) return fail;
    final query = raw.trim();
    if (query.isEmpty || query.length > 5000) {
      return (text: '搜索内容长度无效', failed: true);
    }
    final op = RegExp(
      r'^(knowledge_save|knowledge_search|lora_search|web_read|web_search)\s+(.+)$',
      dotAll: true,
    ).firstMatch(query);
    final mode = op?.group(1) ?? 'web_search';
    final value = (op?.group(2) ?? query).trim();
    if (['knowledge_save', 'knowledge_search', 'lora_search'].contains(mode)) {
      final parts = value.split('|');
      try {
        final result = await archive?.call(
          mode,
          parts.first.trim(),
          parts.skip(1).join('|').trim(),
        );
        return result ?? (text: '未匹配到唯一的可分享 LoRA，请提供准确名称。', failed: true);
      } catch (_) {
        return (text: '档案未授权、不可联网或查询失败。', failed: true);
      }
    }
    final page = mode == 'web_read';
    if (page && cfg.option('read', 'on') != 'on') {
      return (text: '网页读取已关闭', failed: true);
    }
    if (!page &&
        (value.length > 400 ||
            RegExp(
              r'([A-Za-z]:[\\/]|\\\\|file:|data:|Bearer\s|sk-[a-zA-Z0-9_-]{12,})',
              caseSensitive: false,
            ).hasMatch(value))) {
      return (text: '请仅发送公开搜索关键词', failed: true);
    }
    if (!identical(cfg, _last)) {
      clear();
      _last = cfg;
    }
    final last = _cache[query];
    final ttl = Duration(hours: cfg.limit('hours', 24, 168));
    if (!test &&
        cfg.option('cache', 'on') == 'on' &&
        last != null &&
        DateTime.now().difference(last.at) < ttl) {
      return (text: '[缓存] ${last.text}', failed: false);
    }
    final engines = page
        ? [if (cfg.option('jinaReader') == 'on') 'Jina Reader', '网页']
        : cfg.usableSearch;
    if (engines.isEmpty) return fail;
    final errors = <String>[];
    for (final engine in engines) {
      try {
        String text;
        if (page) {
          final uri = Uri.tryParse(value);
          if (uri == null || !webUri(uri)) {
            throw const SearchProblem('仅支持公开 HTTPS 网页');
          }
          final String pageText;
          if (engine == 'Jina Reader') {
            final key = cfg.searchKey('Jina Search');
            if (key.isEmpty) throw const SearchProblem('需要 Jina API Key');
            if (uri.hasQuery || uri.hasFragment) {
              throw const SearchProblem('不向 Reader 转发含查询参数或片段的链接');
            }
            pageText = await fetch(
              Uri.parse('https://r.jina.ai/$uri'),
              {'Authorization': 'Bearer $key', 'Accept': 'text/plain'},
              null,
              false,
            );
          } else {
            pageText = cfg.option('fakeIp') == 'on' && fetch == fetchSearch
                ? await fetchSearch(uri, {}, null, true, allowFakeIp: true)
                : await fetch(uri, {}, null, true);
          }
          final body = plainWebText(pageText, 3200);
          if (body.isEmpty) throw const SearchProblem('网页未提供正文');
          text = '$uri\n$body';
        } else if (engine == '原生' || engine == 'MCP') {
          final runner = engine == '原生' ? native : mcp;
          if (runner == null) throw const SearchProblem('服务未连接');
          final result = await runner(
            value,
          ).timeout(const Duration(seconds: 65));
          if (result.failed || result.text.trim().isEmpty) {
            throw const SearchProblem('无可用结果，请检查接口');
          }
          text = result.text;
        } else {
          text = await _search(cfg, engine, value);
        }
        final full = '[$engine] $text';
        if (!test && cfg.option('cache', 'on') == 'on') {
          if (_cache.length >= 100) _cache.remove(_cache.keys.first);
          _cache[query] = (at: DateTime.now(), text: full);
        }
        return (text: full, failed: false);
      } catch (e) {
        final reason = e is SearchProblem
            ? e.message
            : e is TimeoutException
            ? '超时'
            : e is FormatException
            ? '返回格式无效'
            : '连接失败';
        errors.add('$engine · $reason');
        if (cfg.option('fallback', 'on') != 'on') break;
      }
    }
    return (text: errors.join('\n'), failed: true);
  }

  Future<String> _search(AppConfig cfg, String provider, String q) async {
    final count = cfg.limit('count', 5, 10);
    final key = cfg.searchKey(provider);
    late String data;
    switch (provider) {
      case 'DuckDuckGo':
        final url = Uri.https('html.duckduckgo.com', '/html/', {'q': q});
        final doc = html.parse(
          await fetch(url, {'Accept': 'text/html'}, null, false),
        );
        final hits = <Map<String, String>>[];
        for (final node in doc.querySelectorAll('.result:not(.result--ad)')) {
          final a = node.querySelector('a.result__a');
          final link = Uri.tryParse(a?.attributes['href'] ?? '');
          if (link == null || a == null) continue;
          final target = url.resolveUri(link);
          final wrapped =
              target.host == 'duckduckgo.com' ||
              target.host.endsWith('.duckduckgo.com');
          final href = wrapped
              ? target.queryParameters['uddg']
              : target.toString();
          if (href == null) continue;
          hits.add({
            'title': a.text,
            'url': href,
            'content': node.querySelector('.result__snippet')?.text ?? '',
          });
          if (hits.length == count) break;
        }
        if (hits.isEmpty) throw const SearchProblem('未返回结果，可能需要验证或网络不可用');
        data = jsonEncode({'results': hits});
      case 'Exa':
        data = await fetch(
          Uri.https('api.exa.ai', '/search'),
          {'x-api-key': key},
          {
            'query': q,
            'numResults': count,
            'contents': {'highlights': true},
          },
          false,
        );
      case 'Serper':
        data = await fetch(
          Uri.https('google.serper.dev', '/search'),
          {'X-API-KEY': key},
          {'q': q},
          false,
        );
      case 'Jina Search':
        data = await fetch(
          Uri.https('s.jina.ai', '/', {'q': q}),
          {
            'Authorization': 'Bearer $key',
            'Accept': 'application/json',
            'X-Respond-With': 'no-content',
          },
          null,
          false,
        );
      case 'SerpApi':
        data = await fetch(
          Uri.https('serpapi.com', '/search.json', {
            'q': q,
            'engine': 'google',
            'api_key': key,
          }),
          {},
          null,
          false,
        );
      case 'Tavily':
        data = await fetch(
          Uri.https('api.tavily.com', '/search'),
          {'Authorization': 'Bearer $key'},
          {'query': q, 'max_results': count, 'search_depth': 'basic'},
          false,
        );
      case 'Brave':
        data = await fetch(
          Uri.https('api.search.brave.com', '/res/v1/web/search', {
            'q': q,
            'count': '$count',
          }),
          {'X-Subscription-Token': key, 'Accept': 'application/json'},
          null,
          false,
        );
      default:
        final u = Uri.parse(cfg.option('url').trim());
        if (!['http', 'https'].contains(u.scheme) ||
            u.host.isEmpty ||
            u.userInfo.isNotEmpty ||
            u.hasQuery ||
            u.hasFragment) {
          throw const SearchProblem('请检查 SearXNG 地址');
        }
        final path = u.path.replaceFirst(RegExp(r'(/search)?/*$'), '');
        data = await fetch(
          u.replace(
            path: '$path/search',
            queryParameters: {'q': q, 'format': 'json'},
          ),
          {},
          null,
          false,
        );
    }
    final obj = jsonDecode(data);
    final section = provider == 'Brave' ? obj['web'] : obj;
    final field = switch (provider) {
      'Serper' => 'organic',
      'SerpApi' => 'organic_results',
      'Jina Search' => 'data',
      _ => 'results',
    };
    final rows = section is Map ? section[field] as List? : null;
    final lines = <String>[];
    for (final row in rows ?? []) {
      if (row is! Map) continue;
      final uri = Uri.tryParse((row['url'] ?? row['link'])?.toString() ?? '');
      if (uri == null ||
          uri.host.isEmpty ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.userInfo.isNotEmpty ||
          uri.toString().length > 550) {
        continue;
      }
      final title = plainWebText(row['title']?.toString() ?? '', 100);
      final snippet = plainWebText(
        (row['snippet'] ??
                row['description'] ??
                row['content'] ??
                (row['highlights'] is List
                    ? (row['highlights'] as List).join(' ')
                    : ''))
            .toString(),
        (2200 / count).floor(),
      );
      lines.add('[${lines.length + 1}] $title\n$uri\n$snippet');
      if (lines.length >= count) break;
    }
    if (lines.isEmpty) throw const SearchProblem('无搜索结果');
    return lines.join('\n');
  }
}

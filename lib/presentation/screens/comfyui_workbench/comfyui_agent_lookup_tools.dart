import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../core/autocomplete/completion_models.dart';
import '../../../core/autocomplete/tag_catalog_repository.dart';
import '../../../core/cache/danbooru_image_cache_manager.dart';
import '../../../core/database/asset_database_manager.dart';
import '../../../core/nai_agent/agent_tool.dart';
import '../../../core/nai_agent/attachment_image.dart';
import '../../../core/utils/nai_resolution_adapter.dart';
import '../../../core/utils/tag_normalizer.dart';
import '../../../core/wiki/tag_wiki_repository.dart';
import '../../../data/datasources/remote/gelbooru_api_service.dart';
import '../../../data/datasources/remote/online_gallery/ai_tag_gallery_source_adapter.dart';
import '../../../data/datasources/remote/online_gallery/donmai_gallery_source_adapter.dart';
import '../../../data/datasources/remote/online_gallery/gallery_source_adapter.dart';
import '../../../data/datasources/remote/online_gallery/gelbooru_gallery_source_adapter.dart';
import '../../../data/models/online_gallery/gallery_item.dart';
import '../../../data/models/online_gallery/gallery_source.dart';
import '../../prompt_assistant/services/provider_adapters/prompt_assistant_adapter.dart';

typedef ComfyUIWebSearchTarget = ({
  String source,
  String kind,
  Uri Function(String query, int limit) uri,
  Uri Function(String title)? pageUri,
});

/// Standalone lookup & image inspection tools reused from Studio for the
/// ComfyUI Workbench Agent (`web_search`, `web_fetch`, `online_gallery`,
/// `wiki_query`, `tag_query`, `image_read`).
class ComfyUIAgentLookupTools {
  ComfyUIAgentLookupTools({
    required this.isAlive,
    required this.allowsImages,
    this.loadCanvasImage,
    Dio? dio,
    Map<GallerySourceId, GallerySourceAdapter>? adapters,
    TagWikiRepository? wikiRepository,
    TagCatalogRepository? catalogRepository,
    Future<Uint8List> Function(String url)? fetchImageBytes,
    List<ComfyUIWebSearchTarget>? webSearchTargets,
    this.allowLoopbackForTesting = false,
  }) : _ownsDio = dio == null,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
             ),
           ),
       _adaptersOverride = adapters,
       _wikiOverride = wikiRepository,
       _catalogOverride = catalogRepository,
       _fetchImageBytes = fetchImageBytes,
       _webSearchTargetsOverride = webSearchTargets;

  final bool Function() isAlive;
  final bool Function() allowsImages;
  final Future<({Uint8List bytes, String name})?> Function()? loadCanvasImage;
  final bool allowLoopbackForTesting;

  final bool _ownsDio;
  final Dio _dio;
  final Map<GallerySourceId, GallerySourceAdapter>? _adaptersOverride;
  final TagWikiRepository? _wikiOverride;
  final TagCatalogRepository? _catalogOverride;
  final Future<Uint8List> Function(String url)? _fetchImageBytes;
  final List<ComfyUIWebSearchTarget>? _webSearchTargetsOverride;

  late final Map<GallerySourceId, GallerySourceAdapter> _adapters =
      _adaptersOverride ??
      {
        GallerySourceId.danbooru: DonmaiGallerySourceAdapter(
          sourceId: GallerySourceId.danbooru,
          dio: _dio,
        ),
        GallerySourceId.safebooru: DonmaiGallerySourceAdapter(
          sourceId: GallerySourceId.safebooru,
          dio: _dio,
        ),
        GallerySourceId.gelbooru: GelbooruGallerySourceAdapter(
          dio: _dio,
          apiService: GelbooruApiService(_dio),
          credentials: () async => null,
          markCredentialsInvalid: () {},
        ),
        GallerySourceId.aiTag: AiTagGallerySourceAdapter(dio: _dio),
      };

  TagCatalogRepository? _ownedCatalog;
  final Map<String, GalleryItem> _cachedItems = {};
  static bool _sqfliteReady = false;

  void _ensureSqflite() {
    if (_sqfliteReady) return;
    sqfliteFfiInit();
    _sqfliteReady = true;
  }

  TagWikiRepository _wikiRepo() {
    if (_wikiOverride case final repo?) return repo;
    _ensureSqflite();
    return AssetTagWikiRepository(AssetDatabaseManager.instance.ensureTagWikiDb);
  }

  TagCatalogRepository _catalogRepo() {
    if (_catalogOverride case final repo?) return repo;
    _ensureSqflite();
    return _ownedCatalog ??= TagCatalogRepository();
  }

  Future<void> dispose() async {
    await _ownedCatalog?.dispose();
    _ownedCatalog = null;
    if (_ownsDio) _dio.close(force: true);
  }

  void _check(NaiAgentCancellation token) {
    token.check();
    if (!isAlive()) {
      throw const NaiAgentToolError('closed', 'Workbench session closed');
    }
  }

  bool handles(String name) => const {
    'web_search',
    'web_fetch',
    'online_gallery',
    'wiki_query',
    'tag_query',
    'image_read',
  }.contains(name);

  Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) => switch (name) {
    'web_search' => _webSearch(params, cancellation),
    'web_fetch' => _webFetch(params, cancellation),
    'online_gallery' => _onlineGallery(params, cancellation),
    'wiki_query' => _wikiQuery(params, cancellation),
    'tag_query' => _tagQuery(params, cancellation),
    'image_read' => _imageRead(params, cancellation),
    _ => throw const NaiAgentToolError('unknown_tool', 'Unknown lookup tool'),
  };

  GallerySourceId _source(Object? value) {
    final key = value ?? 'danbooru';
    return GallerySourceId.values.where((s) => s.key == key).firstOrNull ??
        (throw const NaiAgentToolError(
          'invalid_source',
          'Unknown online gallery source. Choose danbooru, safebooru, gelbooru, or ai_tag.',
        ));
  }

  Map<String, dynamic> _workSummary(GalleryItem item, int page) => {
    'image_id': 'online:${item.stableKey}:$page',
    'source': item.sourceId.key,
    'source_url': item.postUrl,
    'page': page,
    'page_count': item.mediaCount,
    if (item.title != null) 'title': item.title,
    if (item.author != null) 'author': item.author,
    if (item.aiType != null) 'ai_type': item.aiType,
    if (item.rating != null &&
        (gallerySourceCapabilities[item.sourceId]?.supportsRatings ?? false))
      'rating': item.rating,
  };

  Future<({GalleryDetail detail, int page})> _resolveOnline(
    Object? id,
    Object? requestedPage,
    NaiAgentCancellation token,
  ) async {
    final match = id is String
        ? RegExp(
            r'^online:([a-z_]+):([1-9][0-9]*):([1-9][0-9]*)$',
          ).firstMatch(id)
        : null;
    final workId = int.tryParse(match?[2] ?? '');
    var page = int.tryParse(match?[3] ?? '');
    if (match == null || workId == null || page == null) {
      throw const NaiAgentToolError(
        'invalid_image',
        'Provide an image_id returned by online_gallery (online:<source>:<work>:<page>).',
      );
    }
    if (requestedPage != null) {
      if (requestedPage is! int || requestedPage < 1) {
        throw const NaiAgentToolError('invalid_page', 'Pages start at 1.');
      }
      page = requestedPage;
    }
    final source = _source(match[1]);
    final adapter = _adapters[source]!;
    final cached = _cachedItems['${source.key}:$workId'];
    final item = cached ?? GalleryItem(id: workId, sourceId: source);
    final cancel = CancelToken();
    var finished = false;
    token.whenCancelled.then((_) {
      if (!finished) cancel.cancel();
    });
    late final GalleryDetail detail;
    try {
      detail = await adapter.detail(item, cancelToken: cancel);
    } finally {
      finished = true;
      _check(token);
    }
    if (page > detail.media.length) {
      throw const NaiAgentToolError(
        'invalid_page',
        'No such page in this work.',
      );
    }
    return (detail: detail, page: page);
  }

  Map<String, dynamic> _detailJson(({GalleryDetail detail, int page}) work) {
    final (:detail, :page) = work;
    final media = detail.media[page - 1];
    return {
      ..._workSummary(detail.item, page),
      'page_count': detail.media.length,
      'tags': detail.item.tags,
      if (detail.description != null) 'description': detail.description,
      if (media.width > 0) 'width': media.width,
      if (media.height > 0) 'height': media.height,
      if (media.prompt != null) 'prompt': media.prompt,
      if (media.negativePrompt != null) 'negative_prompt': media.negativePrompt,
      ...media.metadata,
    };
  }

  Future<Map<String, dynamic>> _onlineGallery(
    Map<String, dynamic> args,
    NaiAgentCancellation token,
  ) async {
    _check(token);
    try {
      switch (args['action']) {
        case 'search':
          final source = _source(args['source']);
          final adapter = _adapters[source]!;
          final query = args['query'] ?? '';
          final prompt = args['prompt'] ?? '';
          final limit = args['limit'] ?? 8;
          final cursor = args['cursor'] ?? '1';
          final match = cursor is String
              ? RegExp(r'^([ab]?[1-9][0-9]*)(?:/([0-9]+))?$').firstMatch(cursor)
              : null;
          final offset = int.tryParse(match?[2] ?? '0');
          if (match == null ||
              offset == null ||
              limit is! int ||
              limit < 1 ||
              limit > 20 ||
              query is! String ||
              prompt is! String ||
              query.length > 500 ||
              prompt.length > 500) {
            throw const NaiAgentToolError(
              'invalid_search',
              'Use a valid cursor, limit 1..20, and query up to 500 characters.',
            );
          }
          if (prompt.isNotEmpty &&
              !(gallerySourceCapabilities[source]?.supportsPromptQuery ??
                  false)) {
            throw const NaiAgentToolError(
              'unsupported_filter',
              'Prompt search is only available on ai_tag.',
            );
          }
          final sourceCursor = match[1]!;
          final cancel = CancelToken();
          var finished = false;
          token.whenCancelled.then((_) {
            if (!finished) cancel.cancel();
          });
          late final GalleryPage page;
          try {
            page = await adapter.search(
              GallerySearchRequest(
                cursor: sourceCursor,
                pageSize: limit.clamp(1, 20),
                query: query,
                prompt: prompt,
              ),
              cancelToken: cancel,
            );
          } finally {
            finished = true;
            _check(token);
          }
          final items = page.items.skip(offset).take(limit).toList();
          for (final item in items) {
            _cachedItems[item.stableKey] = item;
          }
          final end = offset + items.length;
          return naiAgentTextResult({
            'source': source.key,
            'items': [
              for (final item in items)
                {
                  ..._workSummary(item, 1),
                  'tags': item.tags.take(24).toList(),
                },
            ],
            'next_cursor': end < page.items.length
                ? '$sourceCursor/$end'
                : page.hasMore && page.nextCursor != sourceCursor
                ? page.nextCursor
                : null,
          });
        case 'detail':
          return naiAgentTextResult(
            _detailJson(
              await _resolveOnline(args['image_id'], args['page'], token),
            ),
          );
        case 'current':
        case 'download':
          throw const NaiAgentToolError(
            'unsupported_action',
            'Use action=search or action=detail in ComfyUI Workbench, and inspect images with image_read.',
          );
        default:
          throw const NaiAgentToolError(
            'invalid_action',
            'Choose search or detail.',
          );
      }
    } on GallerySourceException catch (error) {
      throw NaiAgentToolError(
        error.code.name,
        'Online gallery request failed: ${error.code.name}',
      );
    }
  }

  Future<Map<String, dynamic>> _wikiQuery(
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) async {
    cancellation.check();
    final tags = params['tags'];
    if (tags is! List ||
        tags.isEmpty ||
        tags.length > 20 ||
        tags.any((tag) => tag is! String || tag.trim().isEmpty)) {
      throw const NaiAgentToolError(
        'invalid_tags',
        'Provide 1 to 20 canonical tags',
      );
    }
    final offset = params['offset'] ?? 0;
    final limit = params['limit'] ?? 12000;
    if (offset is! int ||
        offset < 0 ||
        limit is! int ||
        limit < 1 ||
        limit > 24000) {
      throw const NaiAgentToolError(
        'invalid_page',
        'Expected offset >= 0 and limit 1 to 24000 characters',
      );
    }
    final names = tags.cast<String>().map(TagNormalizer.normalize).toSet();
    try {
      final pages = await _wikiRepo().findAll(names);
      cancellation.check();
      final bodyLimit = (limit ~/ pages.length.clamp(1, 20)).clamp(1, limit);
      return naiAgentTextResult({
        'pages': [
          for (final tag in names)
            if (pages[tag] case final page?)
              {
                'tag': tag,
                'source_url': page.sourceUrl,
                'body': page.body.substring(
                  offset.clamp(0, page.body.length),
                  (offset + bodyLimit).clamp(0, page.body.length),
                ),
                'body_language': 'source',
                'total_characters': page.body.length,
                'next_offset': offset + bodyLimit < page.body.length
                    ? offset + bodyLimit
                    : null,
              }
            else
              {'tag': tag, 'found': false},
        ],
        'source': 'local_wiki',
        'body_limit_per_page': bodyLimit,
      });
    } on NaiAgentToolError {
      rethrow;
    } catch (_) {
      return naiAgentTextResult({
        'pages': const [],
        'available': false,
        'note': 'Offline wiki database unavailable; use online_gallery instead.',
      });
    }
  }

  Future<Map<String, dynamic>> _tagQuery(
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) async {
    cancellation.check();
    final query = params['query'];
    final limit = params['limit'] ?? 20;
    if (query is! String ||
        query.trim().isEmpty ||
        query.length > 200 ||
        limit is! int ||
        limit < 1 ||
        limit > 100) {
      throw const NaiAgentToolError(
        'invalid_query',
        'Provide an English tag query and limit 1 to 100',
      );
    }
    try {
      final repo = _catalogRepo();
      final matches = params['contains'] == true
          ? await repo.searchContains(query, limit: limit)
          : await repo.search(
              CompletionQuery(
                fullText: query,
                cursorPosition: query.length,
                token: TagNormalizer.normalize(query),
                replacementRange: TextReplacementRange(
                  start: 0,
                  end: query.length,
                ),
                existingTags: const {},
                limit: limit,
                locale: 'en',
              ),
            );
      cancellation.check();
      return naiAgentTextResult({
        'tags': [
          for (final candidate in matches)
            {
              'tag': candidate.canonicalTag,
              'category': candidate.category.name,
              'post_count': candidate.postCount,
              'aliases': candidate.aliases,
              if (candidate.matchedAlias != null)
                'matched_alias': candidate.matchedAlias,
            },
        ],
        'source': 'local_catalog',
      });
    } on NaiAgentToolError {
      rethrow;
    } catch (_) {
      return naiAgentTextResult({
        'tags': const [],
        'available': false,
        'note': 'Offline tag catalog unavailable; use online_gallery instead.',
      });
    }
  }

  Future<Uint8List> _downloadBytes(
    String url,
    NaiAgentCancellation cancellation,
  ) async {
    if (_fetchImageBytes case final override?) {
      return override(url);
    }
    final cancel = CancelToken();
    var done = false;
    cancellation.whenCancelled.then((_) {
      if (!done) cancel.cancel();
    });
    try {
      final response = await _dio.get<List<int>>(
        url,
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.bytes,
          headers: onlineGalleryImageHeadersForUrl(url),
        ),
      );
      final data = response.data;
      if (data == null || data.isEmpty) {
        throw const NaiAgentToolError(
          'image_unavailable',
          'Empty image response',
        );
      }
      return Uint8List.fromList(data);
    } finally {
      done = true;
      _check(cancellation);
    }
  }

  Future<Map<String, dynamic>> _imageRead(
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) async {
    _check(cancellation);
    final metadataOnly = params['metadata_only'] == true;
    if (!allowsImages() && !metadataOnly) {
      throw const NaiAgentToolError(
        'vision_unavailable',
        'Enable image input on this model in Agent Model Settings to view images visually.',
      );
    }
    final imageId = params['image_id'];
    if (imageId is! String || imageId.isEmpty) {
      throw const NaiAgentToolError(
        'invalid_image',
        'Provide image_id (online:<source>:<work>:<page> or selected).',
      );
    }
    late Uint8List rawBytes;
    Map<String, dynamic>? metadata;
    if (imageId == 'selected' || imageId == 'canvas') {
      final canvas = await loadCanvasImage?.call();
      if (canvas == null || canvas.bytes.isEmpty) {
        throw const NaiAgentToolError(
          'image_missing',
          'No generated image is currently shown on the canvas.',
        );
      }
      rawBytes = canvas.bytes;
    } else if (imageId.startsWith('online:')) {
      final work = await _resolveOnline(imageId, null, cancellation);
      final item = work.detail.item;
      final media = work.detail.media[work.page - 1];
      final url = [
        media.displayUrl,
        media.previewUrl,
        media.downloadUrl,
        item.fileUrl ?? '',
      ].firstWhere((u) => u.isNotEmpty, orElse: () => '');
      if (url.isEmpty) {
        throw const NaiAgentToolError(
          'image_unavailable',
          'No preview is available for this online post.',
        );
      }
      rawBytes = await _downloadBytes(url, cancellation);
      metadata = {..._detailJson(work), 'representation': 'online_preview'};
    } else {
      throw const NaiAgentToolError(
        'invalid_image',
        'Unsupported image_id; use online:<source>:<work>:<page> or selected.',
      );
    }

    final size = NaiResolutionAdapter.readImageSize(rawBytes);
    final mime = agentImageMime(rawBytes);
    if (size == null || mime == null) {
      throw const NaiAgentToolError(
        'invalid_image',
        'Unsupported or corrupted image bytes',
      );
    }
    metadata ??= readNaiAttachmentMetadata(rawBytes);
    final originalInfo = {
      'image_id': imageId,
      'width': size.$1,
      'height': size.$2,
      'source_bytes': rawBytes.length,
      'source_mime': mime,
      'metadata': metadata,
    };
    if (metadataOnly) return naiAgentTextResult(originalInfo);
    final visual = await agentAttachmentVisualBytes(rawBytes, mime);
    final optimized = await optimizePromptAssistantImagePartForUpload(
      PromptAssistantImagePart(
        bytes: visual,
        mimeType: mime == 'image/bmp' ? 'image/png' : mime,
      ),
    );
    _check(cancellation);
    if (optimized.bytes.length > promptAssistantImageUploadMaxBytes) {
      throw const NaiAgentToolError(
        'image_too_large',
        'Image could not fit the model upload limit',
      );
    }
    final info = {
      ...originalInfo,
      'sent_bytes': optimized.bytes.length,
      'sent_mime': optimized.mimeType,
    };
    return {
      'content': [
        {'type': 'text', 'text': jsonEncode(info)},
        {
          'type': 'image',
          'mimeType': optimized.mimeType,
          'data': base64Encode(optimized.bytes),
        },
      ],
      'details': info,
    };
  }

  static const _webUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const _maxWebResponseBytes = 2 * 1024 * 1024;

  static List<ComfyUIWebSearchTarget> get _defaultWebSearchTargets => [
    (
      source: 'duckduckgo',
      kind: 'ddg_html',
      uri: (query, _) =>
          Uri.https('html.duckduckgo.com', '/html/', {'q': query}),
      pageUri: null,
    ),
    (
      source: 'moegirl',
      kind: 'mediawiki_json',
      uri: (query, limit) => Uri.https('zh.moegirl.org.cn', '/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': query,
        'format': 'json',
        'utf8': '1',
        'srlimit': '$limit',
      }),
      pageUri: (title) =>
          Uri.https('zh.moegirl.org.cn', '/${title.replaceAll(' ', '_')}'),
    ),
    (
      source: 'bing',
      kind: 'bing_html',
      uri: (query, limit) => Uri.https('cn.bing.com', '/search', {
        'q': query,
        'count': '$limit',
        'setlang': 'zh-CN',
      }),
      pageUri: null,
    ),
    (
      source: 'prts_wiki',
      kind: 'mediawiki_json',
      uri: (query, limit) => Uri.https('prts.wiki', '/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': query,
        'format': 'json',
        'utf8': '1',
        'srlimit': '$limit',
      }),
      pageUri: (title) =>
          Uri.https('prts.wiki', '/w/${title.replaceAll(' ', '_')}'),
    ),
    (
      source: 'wikipedia_zh',
      kind: 'mediawiki_json',
      uri: (query, limit) => Uri.https('zh.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'list': 'search',
        'srsearch': query,
        'format': 'json',
        'utf8': '1',
        'srlimit': '$limit',
      }),
      pageUri: (title) =>
          Uri.https('zh.wikipedia.org', '/wiki/${title.replaceAll(' ', '_')}'),
    ),
  ];

  bool _isDisallowedIp(InternetAddress addr) {
    if (allowLoopbackForTesting && addr.isLoopback) return false;
    if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
    final bytes = addr.rawAddress;
    if (addr.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0], b = bytes[1];
      if (a == 0 || a == 10 || a == 127) return true;
      if (a == 169 && b == 254) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
      if (a == 100 && b >= 64 && b <= 127) return true;
      return false;
    }
    if (addr.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final isUnspecified = bytes.every((byte) => byte == 0);
      if (isUnspecified) return true;
      if ((bytes[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true; // fe80::/10
      final isV4Mapped =
          bytes.take(10).every((byte) => byte == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (isV4Mapped) {
        return _isDisallowedIp(
          InternetAddress.fromRawAddress(Uint8List.fromList(bytes.sublist(12))),
        );
      }
      return false;
    }
    return true;
  }

  Future<Uri> _validateWebUri(Uri uri) async {
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') ||
        uri.host.trim().isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const NaiAgentToolError(
        'invalid_url',
        'Only public http/https URLs without embedded credentials are allowed.',
      );
    }
    final host = uri.host.trim();
    final lowerHost = host.toLowerCase();
    if (!allowLoopbackForTesting &&
        (lowerHost == 'localhost' || lowerHost.endsWith('.local'))) {
      throw const NaiAgentToolError(
        'blocked_url',
        'Localhost and private network URLs are not permitted.',
      );
    }
    final parsed = InternetAddress.tryParse(host);
    if (parsed != null) {
      if (_isDisallowedIp(parsed)) {
        throw const NaiAgentToolError(
          'blocked_url',
          'Private or local IP addresses are not permitted.',
        );
      }
      return uri;
    }
    if (!allowLoopbackForTesting) {
      try {
        final resolved = await InternetAddress.lookup(host);
        if (resolved.isEmpty || resolved.any(_isDisallowedIp)) {
          throw const NaiAgentToolError(
            'blocked_url',
            'Resolved host points to a private or non-public address.',
          );
        }
      } on NaiAgentToolError {
        rethrow;
      } catch (_) {
        // Defer DNS errors to the actual HTTP request so proxy setups work.
      }
    }
    return uri;
  }

  Future<({Uri finalUri, String contentType, String body})> _fetchWebText(
    Uri initialUri,
    NaiAgentCancellation cancellation, {
    Duration timeout = const Duration(seconds: 12),
    Map<String, String> headers = const {},
  }) async {
    var current = await _validateWebUri(initialUri);
    for (var hop = 0; hop < 4; hop++) {
      _check(cancellation);
      final cancel = CancelToken();
      var finished = false;
      cancellation.whenCancelled.then((_) {
        if (!finished) cancel.cancel();
      });
      late final Response<List<int>> response;
      try {
        response = await _dio.getUri<List<int>>(
          current,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: false,
            validateStatus: (status) => status != null && status < 500,
            sendTimeout: timeout,
            receiveTimeout: timeout,
            headers: {
              'User-Agent': _webUserAgent,
              'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
              ...headers,
            },
          ),
        );
      } finally {
        finished = true;
        _check(cancellation);
      }
      final status = response.statusCode ?? 0;
      if (status >= 300 && status < 400) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.trim().isEmpty) {
          throw NaiAgentToolError('http_$status', 'Redirect missing Location.');
        }
        current = await _validateWebUri(current.resolve(location.trim()));
        continue;
      }
      if (status < 200 || status >= 300) {
        throw NaiAgentToolError(
          'http_$status',
          'Web request failed with status $status.',
        );
      }
      final rawBytes = response.data ?? const <int>[];
      final bounded = rawBytes.length > _maxWebResponseBytes
          ? rawBytes.sublist(0, _maxWebResponseBytes)
          : rawBytes;
      final contentType =
          (response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
              .toLowerCase();
      return (
        finalUri: current,
        contentType: contentType,
        body: utf8.decode(bounded, allowMalformed: true),
      );
    }
    throw const NaiAgentToolError(
      'too_many_redirects',
      'Exceeded maximum web redirects.',
    );
  }

  static String? _unwrapSearchHref(String? rawHref) {
    if (rawHref == null) return null;
    final trimmed = rawHref.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed.startsWith('//') ? 'https:$trimmed' : trimmed);
    if (uri == null) return null;
    final ddg = uri.queryParameters['uddg'];
    if (ddg != null && ddg.startsWith('http')) return ddg;
    if (uri.host.endsWith('bing.com') && uri.path.startsWith('/ck/')) {
      final encoded = uri.queryParameters['u'];
      if (encoded != null && encoded.startsWith('a1') && encoded.length > 2) {
        final payload = encoded.substring(2);
        final padded = payload.padRight((payload.length + 3) ~/ 4 * 4, '=');
        try {
          final decoded = utf8.decode(base64Url.decode(padded));
          if (decoded.startsWith('http')) return decoded;
        } catch (_) {
          // Keep original URI check if decode fails.
        }
      }
    }
    if (uri.scheme == 'http' || uri.scheme == 'https') return uri.toString();
    return null;
  }

  static List<Map<String, String>> _parseBingHtml(String html, String source) {
    final doc = html_parser.parse(html);
    final hits = <Map<String, String>>[];
    for (final item in doc.querySelectorAll('li.b_algo')) {
      final anchor = item.querySelector('h2 a');
      final title = anchor?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
      final url = _unwrapSearchHref(anchor?.attributes['href']);
      if (title.isEmpty || url == null) continue;
      final snippet =
          (item.querySelector('.b_caption p, .b_algoSlug, p')?.text ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
      hits.add({
        'title': title,
        'url': url,
        'snippet': snippet,
        'source': source,
      });
    }
    return hits;
  }

  static List<Map<String, String>> _parseDuckDuckGoHtml(
    String html,
    String source,
  ) {
    final doc = html_parser.parse(html);
    final hits = <Map<String, String>>[];
    for (final item in doc.querySelectorAll('.result')) {
      final anchor = item.querySelector('.result__a');
      final title = anchor?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
      final url = _unwrapSearchHref(anchor?.attributes['href']);
      if (title.isEmpty || url == null) continue;
      final snippet =
          (item.querySelector('.result__snippet')?.text ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
      hits.add({
        'title': title,
        'url': url,
        'snippet': snippet,
        'source': source,
      });
    }
    return hits;
  }

  static List<Map<String, String>> _parseMediaWikiJson(
    String rawJson,
    ComfyUIWebSearchTarget target,
  ) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return const [];
    final query = decoded['query'];
    if (query is! Map) return const [];
    final results = query['search'];
    if (results is! List) return const [];
    final hits = <Map<String, String>>[];
    for (final entry in results.whereType<Map>()) {
      final title = entry['title']?.toString().trim() ?? '';
      if (title.isEmpty) continue;
      final rawSnippet = entry['snippet']?.toString() ?? '';
      final snippet = (html_parser.parseFragment(rawSnippet).text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final pageUrl =
          target.pageUri?.call(title).toString() ??
          target.uri(title, 1).resolve('/wiki/${Uri.encodeComponent(title.replaceAll(' ', '_'))}').toString();
      hits.add({
        'title': title,
        'url': pageUrl,
        'snippet': snippet,
        'source': target.source,
      });
    }
    return hits;
  }

  Future<Map<String, dynamic>> _webSearch(
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) async {
    _check(cancellation);
    final rawQuery = params['query'];
    final limit = params['limit'] ?? 6;
    if (rawQuery is! String ||
        rawQuery.trim().isEmpty ||
        rawQuery.trim().length > 400 ||
        limit is! int ||
        limit < 1 ||
        limit > 10) {
      throw const NaiAgentToolError(
        'invalid_query',
        'Provide a search query up to 400 characters and limit 1 to 10.',
      );
    }
    final query = rawQuery.trim();
    final targets = _webSearchTargetsOverride ?? _defaultWebSearchTargets;
    final perSource = limit.clamp(1, 6);

    final batches = await Future.wait([
      for (final target in targets)
        () async {
          try {
            final res = await _fetchWebText(
              target.uri(query, perSource),
              cancellation,
              timeout: const Duration(seconds: 5),
              headers: target.kind == 'mediawiki_json'
                  ? const {'Accept': 'application/json'}
                  : const {'Accept': 'text/html,application/xhtml+xml'},
            );
            final hits = switch (target.kind) {
              'bing_html' => _parseBingHtml(res.body, target.source),
              'ddg_html' => _parseDuckDuckGoHtml(res.body, target.source),
              'mediawiki_json' => _parseMediaWikiJson(res.body, target),
              _ => const <Map<String, String>>[],
            };
            return (source: target.source, hits: hits, error: null as String?);
          } catch (e) {
            if (e is NaiAgentToolError &&
                (e.code == 'cancelled' || e.code == 'closed')) {
              rethrow;
            }
            return (
              source: target.source,
              hits: const <Map<String, String>>[],
              error: e.toString(),
            );
          }
        }(),
    ]);
    _check(cancellation);

    final merged = <Map<String, String>>[];
    final seenUrls = <String>{};
    var round = 0;
    while (merged.length < limit) {
      var addedInRound = false;
      for (final batch in batches) {
        if (round < batch.hits.length) {
          final hit = batch.hits[round];
          final key = hit['url']!.toLowerCase();
          if (seenUrls.add(key)) {
            merged.add(hit);
            addedInRound = true;
            if (merged.length >= limit) break;
          }
        }
      }
      if (!addedInRound) break;
      round++;
    }

    final errors = <String>[
      for (final batch in batches)
        if (batch.error != null) '${batch.source}: ${batch.error}',
    ];
    return naiAgentTextResult({
      'query': query,
      'results': merged,
      'sources_used': [
        for (final batch in batches)
          if (batch.hits.isNotEmpty) batch.source,
      ],
      if (merged.isEmpty && errors.isNotEmpty) 'errors': errors,
    });
  }

  static ({String title, String text}) _extractHtmlText(String rawHtml) {
    final doc = html_parser.parse(rawHtml);
    final title = doc.querySelector('title')?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    final dom.Element? root =
        doc.querySelector('#mw-content-text, .mw-parser-output, main, article') ??
        doc.body ??
        doc.documentElement;
    if (root == null) return (title: title, text: '');
    for (final noise in root.querySelectorAll(
      'script, style, noscript, svg, template, iframe, nav, footer, .navbox, .toc',
    )) {
      noise.remove();
    }
    final buffer = StringBuffer();
    void visit(dom.Node node) {
      if (node is dom.Text) {
        final cleaned = node.text.replaceAll(RegExp(r'[ \t\r\n]+'), ' ');
        if (cleaned.trim().isNotEmpty) {
          buffer.write(cleaned);
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      final isBlock = const {
        'p',
        'div',
        'section',
        'article',
        'li',
        'tr',
        'h1',
        'h2',
        'h3',
        'h4',
        'h5',
        'h6',
        'br',
        'blockquote',
        'pre',
        'dt',
        'dd',
      }.contains(tag);
      if (isBlock && buffer.isNotEmpty) buffer.write('\n');
      for (final child in node.nodes) {
        visit(child);
      }
      if (isBlock && buffer.isNotEmpty) buffer.write('\n');
    }

    visit(root);
    final normalized = buffer
        .toString()
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r' *\n *'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return (title: title, text: normalized);
  }

  Future<Map<String, dynamic>> _webFetch(
    Map<String, dynamic> params,
    NaiAgentCancellation cancellation,
  ) async {
    _check(cancellation);
    final rawUrl = params['url'];
    final offset = params['offset'] ?? 0;
    final limit = params['limit'] ?? 12000;
    if (rawUrl is! String ||
        rawUrl.trim().isEmpty ||
        rawUrl.trim().length > 2048 ||
        offset is! int ||
        offset < 0 ||
        limit is! int ||
        limit < 200 ||
        limit > 24000) {
      throw const NaiAgentToolError(
        'invalid_fetch_params',
        'Provide a valid http/https url, offset >= 0, and limit 200 to 24000.',
      );
    }
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed == null) {
      throw const NaiAgentToolError('invalid_url', 'Malformed URL.');
    }
    final res = await _fetchWebText(parsed, cancellation);
    var title = '';
    var text = res.body;
    if (res.contentType.contains('html') ||
        text.trimLeft().toLowerCase().startsWith('<!doctype') ||
        text.trimLeft().toLowerCase().startsWith('<html')) {
      final extracted = _extractHtmlText(res.body);
      title = extracted.title;
      text = extracted.text;
    } else {
      text = text.trim();
    }
    final start = offset.clamp(0, text.length);
    final end = (start + limit).clamp(start, text.length);
    return naiAgentTextResult({
      'url': res.finalUri.toString(),
      if (title.isNotEmpty) 'title': title,
      'content': text.substring(start, end),
      'total_characters': text.length,
      'next_offset': end < text.length ? end : null,
    });
  }
}

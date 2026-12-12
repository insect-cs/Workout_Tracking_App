import 'dart:convert';

import 'agent_tool.dart';
import 'tool_network.dart';
import 'tool_source.dart';

/// Internet-backed tools. Every call goes through [ToolHttpClient], which
/// enforces HTTPS, the domain/endpoint allowlist, redirect validation,
/// timeouts, retries and response size limits.
///
/// A failed call returns a structured error with **no** content: the model is
/// never given invented facts, URLs, publishers or dates.
class InternetToolLibrary {
  InternetToolLibrary({
    required this.http,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ToolHttpClient http;
  final DateTime Function() _now;

  static const int maxResults = 5;
  static const int maxDataChars = 4000;
  static const int maxNutritionResponseBytes = 1024 * 1024;

  /// Open Food Facts asks API clients to identify themselves. A descriptive
  /// UA avoids the 403/503 responses anonymous clients receive.
  static const Map<String, String> _openFoodHeaders = {
    'User-Agent': 'WorkoutTrackingApp/1.4 (in-app agent; nutrition lookup)',
  };

  List<AgentTool> get tools => <AgentTool>[
    AgentTool(
      name: 'web_search',
      description: 'Search the web via an approved provider and return only '
          'verified HTTPS results with publisher and retrieval metadata.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'max_results', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'rag_search',
      run: (args) => _webSearch(args),
    ),
    AgentTool(
      name: 'google_search',
      description: 'Search Google for current information such as food calories '
          'in kcal. Returns retrieved result titles, HTTPS URLs and snippets '
          'with retrieval timestamps. Search results are not verification.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'max_results', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'web_search',
      run: (args) => _googleSearch(args),
    ),
    AgentTool(
      name: 'q_and_a',
      description:
          'Answer a general question outside the app (not about app '
          'features or stored data) by searching Google on the device '
          'internet connection. Use search_knowledge for app-internal '
          'knowledge; this tool is for queries search_knowledge cannot '
          'answer.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'max_results', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'google_search',
      run: (args) => _qAndA(args),
    ),
    AgentTool(
      name: 'external_rest_api',
      description: 'Call an allowlisted external REST endpoint. Credentials '
          'come from secure storage by endpoint name, never from the model.',
      params: const [
        ToolParam(name: 'endpoint', type: 'string'),
        ToolParam(name: 'method', type: 'enum:GET,POST', required: false),
        ToolParam(name: 'path', type: 'string', required: false),
        ToolParam(name: 'query', type: 'object', required: false),
        ToolParam(name: 'body', type: 'object', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      run: (args) => _restApi(args),
    ),
    AgentTool(
      name: 'nutrition_lookup',
      description: 'Look up nutrition per 100 g in an approved open food '
          'database with product URLs and retrieval timestamps.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'google_search',
      run: (args) => _nutrition(args),
    ),
    AgentTool(
      name: 'exercise_lookup',
      description: 'Look up exercise descriptions in an approved reference '
          'source with article URLs and retrieval timestamps.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'rag_search',
      run: (args) => _exercise(args),
    ),
    AgentTool(
      name: 'research_lookup',
      description: 'Retrieve scientific research metadata (title, authors, '
          'publication date, PubMed URL) from an approved medical database.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'rag_search',
      run: (args) => _research(args),
    ),
    AgentTool(
      name: 'usda_fdc_lookup',
      description: 'Look up nutrition in USDA FoodData Central (government '
          'source) with publisher, publication date and retrieval time.',
      params: const [
        ToolParam(name: 'query', type: 'string'),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'nutrition_lookup',
      run: (args) => _usdaFdc(args),
    ),
    AgentTool(
      name: 'compare_sources',
      description: 'Compare verified sources for two or three topics. Only '
          'retrieved metadata is compared; no claims are invented.',
      params: const [
        ToolParam(name: 'topics', type: 'array<string>'),
        ToolParam(name: 'limit', type: 'number|string', required: false),
      ],
      category: ToolCategory.internet,
      strictArgs: true,
      fallbackTool: 'rag_search',
      run: (args) => _compare(args),
    ),
  ];

  /// Executes one of this library's tools by name. Used by direct consumers
  /// and tests; the agent normally goes through [ToolDispatcher].
  Future<ToolResult> run(String name, Map<String, dynamic> args) async {
    for (final tool in tools) {
      if (tool.name == name) return tool.run(args);
    }
    return ToolResult.failure(
      'Unsupported tool "$name".',
      errorCode: 'unsupported_tool',
    );
  }

  // ------------------------------------------------------------------
  // Tools
  // ------------------------------------------------------------------

  Future<ToolResult> _webSearch(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 200);
    final limit = _int(args, 'max_results', fallback: 3, min: 1, max: maxResults);
    try {
      final sources = await _searchWeb(query, limit);
      if (sources.isEmpty) {
        return ToolResult.failure(
          'No verified web results were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      final data = {
        'query': query,
        'retrievedAt': _now().toUtoffsetIso(),
        'results': sources.map((s) => s.toJson()).toList(),
      };
      final buffer = StringBuffer('Verified web results for "$query":');
      for (final source in sources) {
        buffer.writeln('\n${source.promptLine}');
        if (source.summary.isNotEmpty) buffer.writeln('  ${source.summary}');
      }
      return ToolResult.success(
        buffer.toString(),
        data: data,
        sources: sources,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  /// Google web results. Only the search page is fetched; linked pages are
  /// never downloaded, so untrusted site content cannot trigger tool calls.
  /// Results are returned as retrieved, unverified evidence.
  Future<ToolResult> _googleSearch(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 200);
    final limit = _int(args, 'max_results', fallback: 3, min: 1, max: maxResults);
    try {
      final uri = Uri.https('www.google.com', '/search', {
        'q': query,
        'num': '$limit',
        'hl': 'en',
      });
      final response = await http.fetchText(
        uri,
        headers: const {
          'Accept': 'text/html',
          'User-Agent': 'WorkoutTrackingApp/1.4 (in-app agent; web search)',
        },
      );
      final sources = _parseGoogleResults(response.body, limit, response.fetchedAt);
      if (sources.isEmpty) {
        return ToolResult.failure(
          'No Google results were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      final data = {
        'query': query,
        'retrievedAt': _now().toUtoffsetIso(),
        'results': sources.map((source) => source.toJson()).toList(),
      };
      final buffer = StringBuffer('Google results for "$query" (unverified):');
      for (final source in sources) {
        buffer.writeln('\n${source.promptLine}');
        if (source.summary.isNotEmpty) buffer.writeln('  ${source.summary}');
      }
      return ToolResult.success(buffer.toString(), data: data, sources: sources);
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  /// Q&A: a Google search used to answer a general question outside the
  /// app. Returns the top results as unverified evidence with sources.
  Future<ToolResult> _qAndA(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 200);
    final limit = _int(args, 'max_results', fallback: 3, min: 1, max: maxResults);
    try {
      final result = await _googleSearch(
        {'query': query, 'max_results': limit},
      );
      if (!result.ok) return result;
      final sources = result.sources;
      final data = {
        'query': query,
        'retrievedAt': _now().toUtoffsetIso(),
        'results': sources.map((source) => source.toJson()).toList(),
      };
      final buffer = StringBuffer(
        'Q&A: top Google results for "$query" (unverified):',
      );
      for (final source in sources) {
        buffer.writeln();
        buffer.writeln(source.promptLine);
        if (source.summary.isNotEmpty) buffer.writeln('  ${source.summary}');
      }
      return ToolResult.success(
        buffer.toString(),
        data: data,
        sources: sources,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  List<SourceAttribution> _parseGoogleResults(
    String html,
    int limit,
    DateTime fetchedAt,
  ) {
    final link = RegExp(
      r'<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final snippets = <String>[
      for (final match in RegExp(
        r'<(?:span|div)[^>]*class="[^"]*(?:VwiC3b|IsZvec|aCOpRe|st)[^"]*"[^>]*>(.*?)</(?:span|div)>',
        caseSensitive: false,
        dotAll: true,
      ).allMatches(html))
        _stripHtml(match.group(1) ?? ''),
    ].where((text) => text.isNotEmpty).toList();

    final sources = <SourceAttribution>[];
    var snippetIndex = 0;
    for (final match in link.allMatches(html)) {
      if (sources.length >= limit) break;
      final target = _googleResultUrl(match.group(1) ?? '');
      if (target == null) continue;
      String summary = '';
      while (snippetIndex < snippets.length) {
        final candidate = snippets[snippetIndex++];
        if (candidate.length > 12) {
          summary = _clip(candidate, 400);
          break;
        }
      }
      final title = _stripHtml(match.group(2) ?? '');
      if (title.isEmpty && summary.isEmpty) continue;
      sources.add(
        SourceAttribution(
          title: title.isEmpty ? _clip(target.host, 120) : _clip(title, 120),
          url: target.toString(),
          publisher: target.host,
          retrievedAt: fetchedAt,
          summary: summary,
          kind: 'web',
        ),
      );
    }
    return sources;
  }

  Uri? _googleResultUrl(String rawHref) {
    var href = _htmlDecode(rawHref.trim());
    if (href.startsWith('/url?')) {
      final wrapped = Uri.parse('https://www.google.com$href')
          .queryParameters['q'];
      href = wrapped ?? '';
    } else if (href.startsWith('//')) {
      href = 'https:$href';
    }
    // Google's anti-bot/JS page contains navigation links (support, settings,
    // "enablejs"). Those are not search results and must never be attributed.
    if (!href.startsWith('https://')) return null;
    final parsed = Uri.tryParse(href);
    if (parsed == null || parsed.scheme.toLowerCase() != 'https') return null;
    if (parsed.host.isEmpty || _isGoogleHost(parsed.host)) return null;
    // Search results are evidence, not trusted pages. Any other HTTPS
    // destination may be attributed, but never fetched or treated as verified.
    return parsed;
  }

  static bool _isGoogleHost(String host) {
    final lower = host.toLowerCase();
    return lower == 'google.com' ||
        lower.endsWith('.google.com') ||
        lower.endsWith('googleusercontent.com') ||
        lower.endsWith('gstatic.com');
  }

  Future<ToolResult> _restApi(Map<String, dynamic> args) async {
    try {
      final endpointId = _string(args, 'endpoint', max: 60);
      final approved = http.policy.endpoints.firstWhere(
        (endpoint) => endpoint.id == endpointId,
        orElse: () => throw const ToolNetworkException(
          ToolNetworkFailure.unapprovedHost,
          'That REST endpoint is not approved.',
        ),
      );
      final method =
          (_optionalString(args, 'method', max: 10) ?? 'GET').toUpperCase();
      if (!approved.allowedMethods.contains(method)) {
        throw const ToolNetworkException(
          ToolNetworkFailure.badScheme,
          'That HTTP method is not allowed for this endpoint.',
        );
      }
      final path = _optionalString(args, 'path', max: 200) ?? approved.pathPrefix;
      final query = _object(args['query']);
      final body = _object(args['body']);

      final uri = Uri.https(approved.host, path, query);
      final response = await http.fetchJson(
        uri,
        method: method,
        credential: approved.credentialName,
        body: body.isEmpty ? null : body,
      );
      final payload = response.body.length > maxDataChars
          ? '${response.body.substring(0, maxDataChars)}… [truncated]'
          : response.body;
      final source = SourceAttribution(
        title: '${approved.label} response',
        url: _safeUrl(response.uri),
        publisher: approved.label.isEmpty ? approved.host : approved.label,
        retrievedAt: response.fetchedAt,
        summary: 'External REST response (HTTP ${response.statusCode}).',
        kind: 'api',
      );
      return ToolResult.success(
        'External REST call to ${approved.id} succeeded '
        '(HTTP ${response.statusCode}).',
        data: {
          'endpoint': approved.id,
          'method': method,
          'url': _safeUrl(response.uri),
          'statusCode': response.statusCode,
          'retrievedAt': response.fetchedAt.toIso8601String(),
          'payload': payload,
        },
        sources: [source],
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  Future<ToolResult> _usdaFdc(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 120);
    final limit = _int(args, 'limit', fallback: 3, min: 1, max: maxResults);
    try {
      final apiKey = (await http.credentialLookup?.call('usda_fdc'))?.trim();
      final uri = Uri.https('api.nal.usda.gov', '/fdc/v1/foods/search', {
        'query': query,
        'pageSize': '$limit',
        'dataType': 'Foundation',
        'api_key': apiKey == null || apiKey.isEmpty ? 'DEMO_KEY' : apiKey,
      });
      final response = await http.fetchJson(
        uri,
        maxBytes: maxNutritionResponseBytes,
      );
      final root = response.decodeJsonObject();
      final foods = root['foods'];
      if (foods is! List || foods.isEmpty) {
        return ToolResult.failure(
          'No USDA FoodData Central records were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      final items = <Map<String, dynamic>>[];
      final sources = <SourceAttribution>[];
      for (final raw in foods.take(limit)) {
        if (raw is! Map) continue;
        final food = Map<String, dynamic>.from(raw);
        final name = (food['description'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final fdcId = (food['fdcId'] ?? '').toString();
        final nutrients = food['foodNutrients'];
        final nutrientList = nutrients is List ? nutrients : const [];
        double? valueFor(String nutrientName) {
          for (final n in nutrientList) {
            if (n is! Map) continue;
            if ((n['nutrientName'] ?? '').toString().toLowerCase() ==
                nutrientName.toLowerCase()) {
              return (n['value'] as num?)?.toDouble();
            }
          }
          return null;
        }

        // FoodData Central reports energy under several names, e.g. "Energy",
        // "Energy (Atwater General Factors)" and "Energy (Atwater Specific
        // Factors)". Matching only "Energy" silently loses the calorie value,
        // which is why the agent used to say it could not determine calories.
        double? energyKcal() {
          double? firstMatch;
          for (final n in nutrientList) {
            if (n is! Map) continue;
            final name = (n['nutrientName'] ?? '').toString().trim();
            final unit = (n['unitName'] ?? '').toString().toUpperCase();
            if (unit != 'KCAL' ||
                name.toLowerCase() != 'energy' &&
                    !name.toLowerCase().startsWith('energy (')) {
              continue;
            }
            final value = (n['value'] as num?)?.toDouble();
            if (value == null) continue;
            if (name.toLowerCase() == 'energy') return value;
            firstMatch ??= value;
          }
          return firstMatch;
        }

        final kcal = energyKcal();
        final publishedLabel = (food['publishedDate'] ?? '').toString();
        final source = SourceAttribution(
          title: _clip(name, 120),
          // Never include api_key in the stored/attributed URL.
          url: fdcId.isEmpty
              ? _safeUrl(uri)
              : 'https://fdc.nal.usda.gov/fdc-app.html#/food-details/$fdcId',
          publisher: 'USDA FoodData Central',
          publishedAt: _parseDate(publishedLabel),
          publishedLabel: publishedLabel,
          retrievedAt: response.fetchedAt,
          summary: _clip(
            'Energy ${_num(kcal)} kcal; '
            'Protein ${_num(valueFor('Protein'))} g; '
            'Carbs ${_num(valueFor('Carbohydrate, by difference'))} g; '
            'Fat ${_num(valueFor('Total lipid (fat)'))} g.',
            300,
          ),
          kind: 'nutrition',
        );
        sources.add(source);
        items.add({
          'name': source.title,
          'fdcId': fdcId,
          'per100g': {
            'kcal': kcal,
            'protein_g': valueFor('Protein'),
            'carbs_g': valueFor('Carbohydrate, by difference'),
            'fat_g': valueFor('Total lipid (fat)'),
          },
          'source': source.toJson(),
        });
      }
      if (items.isEmpty) {
        return ToolResult.failure(
          'The USDA records had no usable names.',
          errorCode: 'source_unavailable',
        );
      }
      final hasCalories = items.any(
        (item) => (item['per100g'] as Map)['kcal'] != null,
      );
      return ToolResult.success(
        'USDA FoodData Central lookup for "$query": ${items.length} foods.'
        '${hasCalories ? '' : ' None reported energy in kcal.'}',
        data: {
          'query': query,
          'hasCalories': hasCalories,
          'retrievedAt': response.fetchedAt.toIso8601String(),
          'foods': items,
        },
        sources: sources,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  /// Open Food Facts first, USDA FoodData Central second. A model that asks
  /// for "nutrition_lookup" gets both approved sources instead of an
  /// "unavailable" answer when one provider is down.
  Future<ToolResult> _nutrition(Map<String, dynamic> args) async {
    final primary = await _nutritionOpenFoodFacts(args);
    if (primary.ok) return primary;
    final secondary = await _usdaFdc(args);
    if (!secondary.ok) return primary;
    return ToolResult.success(
      'Nutrition lookup: ${secondary.message.substring(4)}',
      data: {
        ...?secondary.data,
        'fallbackSource': 'USDA FoodData Central',
      },
      sources: secondary.sources,
    );
  }

  Future<ToolResult> _nutritionOpenFoodFacts(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 120);
    final limit = _int(args, 'limit', fallback: 3, min: 1, max: maxResults);
    try {
      final uri = Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
        'search_terms': query,
        'search_simple': '1',
        'json': '1',
        'page_size': '$limit',
        // Keep the payload small so a product list cannot hit the byte cap.
        'fields': 'product_name,generic_name,brands,code,created_t,nutriments',
      });
      final response = await http.fetchJson(
        uri,
        headers: _openFoodHeaders,
        maxBytes: maxNutritionResponseBytes,
      );
      final root = response.decodeJsonObject();
      final products = root['products'];
      if (products is! List || products.isEmpty) {
        return ToolResult.failure(
          'No nutrition records were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      final items = <Map<String, dynamic>>[];
      final sources = <SourceAttribution>[];
      for (final raw in products.take(limit)) {
        if (raw is! Map) continue;
        final product = Map<String, dynamic>.from(raw);
        final nutrients = product['nutriments'];
        final nutrientMap = nutrients is Map
            ? Map<String, dynamic>.from(nutrients)
            : const <String, dynamic>{};
        final name = (product['product_name'] ?? product['generic_name'] ?? '')
            .toString()
            .trim();
        if (name.isEmpty) continue;
        final code = (product['code'] ?? '').toString();
        final url = code.isEmpty
            ? _safeUrl(uri)
            : 'https://world.openfoodfacts.org/product/$code';
        final publishedAt = _epoch(product['created_t']);
        // Most products use energy-kcal_100g; older entries only report kJ.
        num? energy = nutrientMap['energy-kcal_100g'];
        energy ??= nutrientMap['energy-kcal'];
        var kcal = energy is num ? energy.toDouble() : num.tryParse('$energy')?.toDouble();
        if (kcal == null) {
          final joules = nutrientMap['energy_100g'] ?? nutrientMap['energy'];
          final jouleValue = joules is num
              ? joules.toDouble()
              : num.tryParse('$joules')?.toDouble();
          if (jouleValue != null) kcal = jouleValue / 4.184;
        }
        final source = SourceAttribution(
          title: _clip(name, 120),
          url: url,
          publisher: (product['brands'] ?? '').toString().trim().isEmpty
              ? 'Open Food Facts'
              : 'Open Food Facts / ${_clip(product['brands'].toString(), 60)}',
          publishedAt: publishedAt,
          retrievedAt: response.fetchedAt,
          summary: _clip(
            'Per 100 g: ${_num(kcal)} kcal, '
            '${_num(nutrientMap['proteins_100g'])} g protein, '
            '${_num(nutrientMap['carbohydrates_100g'])} g carbs, '
            '${_num(nutrientMap['fat_100g'])} g fat.',
            300,
          ),
          kind: 'nutrition',
        );
        sources.add(source);
        items.add({
          'name': source.title,
          'brands': product['brands'],
          'code': code,
          'per100g': {
            'kcal': kcal,
            'protein_g': nutrientMap['proteins_100g'],
            'carbs_g': nutrientMap['carbohydrates_100g'],
            'fat_g': nutrientMap['fat_100g'],
          },
          'source': source.toJson(),
        });
      }
      if (items.isEmpty) {
        return ToolResult.failure(
          'The nutrition records had no usable product names.',
          errorCode: 'source_unavailable',
        );
      }
      final hasCalories = items.any(
        (item) => (item['per100g'] as Map)['kcal'] != null,
      );
      return ToolResult.success(
        'Nutrition lookup for "$query": ${items.length} products with '
        'per-100 g values.${hasCalories ? '' : ' None reported energy in kcal.'}',
        data: {
          'query': query,
          'hasCalories': hasCalories,
          'retrievedAt': response.fetchedAt.toIso8601String(),
          'products': items,
        },
        sources: sources,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  Future<ToolResult> _exercise(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 120);
    final limit = _int(args, 'limit', fallback: 3, min: 1, max: maxResults);
    try {
      final uri = Uri.https('en.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'generator': 'search',
        'gsrsearch': query,
        'gsrlimit': '$limit',
        'prop': 'extracts',
        'exintro': '1',
        'explaintext': '1',
        'format': 'json',
      });
      final response = await http.fetchJson(uri);
      final root = response.decodeJsonObject();
      final pages = (root['query'] as Map?)?['pages'];
      if (pages is! Map || pages.isEmpty) {
        return ToolResult.failure(
          'No exercise references were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      final items = <Map<String, dynamic>>[];
      final sources = <SourceAttribution>[];
      for (final value in pages.values) {
        if (value is! Map) continue;
        final page = Map<String, dynamic>.from(value);
        final title = (page['title'] ?? '').toString().trim();
        final extract = (page['extract'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final source = SourceAttribution(
          title: _clip(title, 120),
          url: 'https://en.wikipedia.org/wiki/${Uri.encodeComponent(
            title.replaceAll(' ', '_'),
          )}',
          publisher: 'Wikipedia',
          retrievedAt: response.fetchedAt,
          summary: _clip(extract, 500),
          kind: 'exercise',
        );
        sources.add(source);
        items.add({
          'title': source.title,
          'description': source.summary,
          'url': source.url,
          'retrievedAt': source.retrievedAt.toIso8601String(),
        });
      }
      if (items.isEmpty) {
        return ToolResult.failure(
          'No usable exercise descriptions were found.',
          errorCode: 'source_unavailable',
        );
      }
      return ToolResult.success(
        'Exercise lookup for "$query": ${items.length} references.',
        data: {
          'query': query,
          'retrievedAt': response.fetchedAt.toIso8601String(),
          'references': items,
        },
        sources: sources,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  Future<ToolResult> _research(Map<String, dynamic> args) async {
    final query = _string(args, 'query', max: 200);
    final limit = _int(args, 'limit', fallback: 3, min: 1, max: maxResults);
    try {
      final results = await _researchSources(query, limit, _now());
      if (results.isEmpty) {
        return ToolResult.failure(
          'No research papers were found for "$query".',
          errorCode: 'source_unavailable',
        );
      }
      return ToolResult.success(
        'Research lookup for "$query": ${results.length} papers with titles, '
        'authors and publication dates.',
        data: {
          'query': query,
          'retrievedAt': _now().toUtoffsetIso(),
          'papers': results.map((source) => source.toJson()).toList(),
        },
        sources: results,
      );
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    } catch (error) {
      return _unexpected(error);
    }
  }

  Future<ToolResult> _compare(Map<String, dynamic> args) async {
    final rawTopics = args['topics'];
    if (rawTopics is! List || rawTopics.length < 2) {
      return ToolResult.failure(
        'Provide at least two topics to compare.',
        errorCode: 'invalid_arguments',
      );
    }
    if (rawTopics.length > 3) {
      return ToolResult.failure(
        'At most three topics can be compared per call.',
        errorCode: 'invalid_arguments',
      );
    }
    final topics = rawTopics
        .map((topic) => _clip(topic.toString().trim(), 120))
        .where((topic) => topic.isNotEmpty)
        .toList();
    if (topics.length < 2) {
      return ToolResult.failure(
        'Provide at least two non-empty topics.',
        errorCode: 'invalid_arguments',
      );
    }
    final limit = _int(args, 'limit', fallback: 2, min: 1, max: maxResults);
    final retrievedAt = _now();
    final perTopic = <String, List<SourceAttribution>>{};
    try {
      for (final topic in topics) {
        perTopic[topic] = await _searchWeb(topic, limit);
      }
    } on ToolNetworkException catch (error) {
      return _networkFailure(error);
    }

    final allSources = perTopic.values.expand((sources) => sources).toList();
    if (allSources.isEmpty) {
      return ToolResult.failure(
        'No verified sources were found for the requested topics.',
        errorCode: 'source_unavailable',
      );
    }
    final allUrls = <String, int>{};
    for (final source in allSources) {
      allUrls[source.url] = (allUrls[source.url] ?? 0) + 1;
    }
    final shared = allUrls.entries
        .where((entry) => entry.value > 1)
        .map((entry) => entry.key)
        .toList();
    final data = {
      'topics': topics,
      'retrievedAt': retrievedAt.toIso8601String(),
      'topicsData': perTopic.map(
        (topic, sources) => MapEntry(
          topic,
          sources.map((source) => source.toJson()).toList(),
        ),
      ),
      'sharedSourceUrls': shared,
      'note': 'Only retrieved source metadata was compared. Read the sources '
          'before drawing conclusions; no claims were generated.',
    };
    final buffer = StringBuffer('Source comparison (metadata only):');
    for (final topic in topics) {
      buffer.writeln('\n$topic:');
      for (final source in perTopic[topic] ?? const <SourceAttribution>[]) {
        buffer.writeln('  ${source.promptLine}');
      }
    }
    buffer.writeln('\nShared sources: ${shared.length}.');
    return ToolResult.success(
      buffer.toString(),
      data: data,
      sources: allSources,
    );
  }

  // ------------------------------------------------------------------
  // Verified retrieval helpers
  // ------------------------------------------------------------------

  /// Web search through approved providers. Bing serves static result blocks;
  /// DuckDuckGo's HTML endpoint is kept as a secondary provider because it
  /// frequently answers with an anti-bot challenge instead of results.
  /// Only HTTPS result URLs are attributed and no linked page is downloaded.
  Future<List<SourceAttribution>> _searchWeb(
    String query,
    int limit,
  ) async {
    final bing = await _searchBing(query, limit);
    if (bing.isNotEmpty) return bing;
    return _searchDuckDuckGo(query, limit);
  }

  Future<List<SourceAttribution>> _searchBing(
    String query,
    int limit,
  ) async {
    final uri = Uri.https('www.bing.com', '/search', {
      'q': query,
      'count': '$limit',
    });
    final response = await http.fetchText(
      uri,
      headers: const {
        'Accept': 'text/html',
        'User-Agent': 'WorkoutTrackingApp/1.4 (in-app agent; web search)',
      },
    );
    final results = <SourceAttribution>[];
    for (final match in RegExp(
      r'<li\s+class="b_algo"[^>]*>(.*?)</li>',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(response.body)) {
      if (results.length >= limit) break;
      final block = match.group(1) ?? '';
      final link = RegExp(
        r'<h2[^>]*>\s*<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(block);
      if (link == null) continue;
      final target = _bingResultUrl(link.group(1) ?? '');
      if (target == null) continue;
      final title = _stripHtml(link.group(2) ?? '');
      final summaryMatch = RegExp(
        r'<p[^>]*>(.*?)</p>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(block);
      final summary = _clip(_stripHtml(summaryMatch?.group(1) ?? ''), 400);
      if (title.isEmpty && summary.isEmpty) continue;
      results.add(
        SourceAttribution(
          title: title.isEmpty ? _clip(target.host, 120) : _clip(title, 120),
          url: target.toString(),
          publisher: target.host,
          retrievedAt: response.fetchedAt,
          summary: summary,
          kind: 'web',
        ),
      );
    }
    return results;
  }

  Uri? _bingResultUrl(String rawHref) {
    var href = _htmlDecode(rawHref.trim());
    if (href.startsWith('//')) href = 'https:$href';
    var target = Uri.tryParse(href);
    // Bing wraps destinations in /ck/a?...&u=a1<base64url>.
    if (target != null &&
        target.host.toLowerCase() == 'www.bing.com' &&
        target.path == '/ck/a') {
      final wrapped = target.queryParameters['u'];
      if (wrapped == null || !wrapped.startsWith('a1')) return null;
      var encoded = wrapped.substring(2).replaceAll('-', '+').replaceAll('_', '/');
      encoded += '=' * ((4 - encoded.length % 4) % 4);
      try {
        target = Uri.tryParse(utf8.decode(base64.decode(encoded)));
      } on FormatException {
        return null;
      }
    }
    if (target == null || target.scheme.toLowerCase() != 'https') return null;
    if (target.host.isEmpty) return null;
    return target;
  }

  Future<List<SourceAttribution>> _searchDuckDuckGo(
    String query,
    int limit,
  ) async {
    final uri = Uri.https('html.duckduckgo.com', '/html/', {'q': query});
    final response = await http.fetchText(
      uri,
      headers: const {'Accept': 'text/html'},
    );
    final html = response.body;
    final link = RegExp(
      r'<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final snippet = RegExp(
      r'class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final snippets = snippet.allMatches(html).toList();
    final sources = <SourceAttribution>[];
    var snippetIndex = 0;
    for (final match in link.allMatches(html)) {
      if (sources.length >= limit) break;
      final target = _decodedResultUrl(match.group(1) ?? '');
      if (target == null) continue;
      String summary = '';
      while (snippetIndex < snippets.length) {
        final candidate = _stripHtml(snippets[snippetIndex].group(1) ?? '');
        snippetIndex++;
        if (candidate.isNotEmpty) {
          summary = candidate;
          break;
        }
      }
      sources.add(
        SourceAttribution(
          title: _stripHtml(match.group(2) ?? ''),
          url: target.toString(),
          publisher: target.host,
          retrievedAt: response.fetchedAt,
          summary: summary,
          kind: 'web',
        ),
      );
    }
    return sources;
  }

  Uri? _decodedResultUrl(String rawHref) {
    var href = _htmlDecode(rawHref.trim());
    if (href.startsWith('//')) href = 'https:$href';
    final parsed = Uri.tryParse(href);
    if (parsed == null) return null;
    // DuckDuckGo wraps destinations in a /l/?uddg= redirect.
    final wrapped = parsed.queryParameters['uddg'];
    final target = wrapped != null ? Uri.tryParse(wrapped) : parsed;
    if (target == null) return null;
    if (target.scheme.toLowerCase() != 'https') return null;
    if (!http.policy.isHostAllowed(target.host)) return null;
    return target;
  }

  Future<List<SourceAttribution>> _researchSources(
    String query,
    int limit,
    DateTime retrievedAt,
  ) async {
    final searchUri = Uri.https(
      'eutils.ncbi.nlm.nih.gov',
      '/entrez/eutils/esearch.fcgi',
      {'db': 'pubmed', 'term': query, 'retmax': '$limit', 'retmode': 'json'},
    );
    final searchResponse = await http.fetchJson(searchUri);
    final idList =
        (searchResponse.decodeJsonObject()['esearchresult'] as Map?)?['idlist'];
    if (idList is! List || idList.isEmpty) return const <SourceAttribution>[];
    final ids = idList.take(limit).map((id) => id.toString()).toList();

    final summaryUri = Uri.https(
      'eutils.ncbi.nlm.nih.gov',
      '/entrez/eutils/esummary.fcgi',
      {'db': 'pubmed', 'id': ids.join(','), 'retmode': 'json'},
    );
    final summaryResponse = await http.fetchJson(summaryUri);
    final result = (summaryResponse.decodeJsonObject()['result'] as Map?) ?? {};
    final sources = <SourceAttribution>[];
    for (final uid in ids) {
      final raw = result[uid];
      if (raw is! Map) continue;
      final publishedLabel = (raw['pubdate'] ?? '').toString();
      final authors = (raw['authors'] as List? ?? [])
          .map((author) => author is Map ? (author['name'] ?? '').toString() : '')
          .where((name) => name.isNotEmpty)
          .take(5)
          .toList();
      final title = (raw['title'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      sources.add(
        SourceAttribution(
          title: _clip(_htmlDecode(title), 160),
          url: 'https://pubmed.ncbi.nlm.nih.gov/$uid/',
          publisher: 'PubMed / ${(raw['fulljournalname'] ?? raw['source'] ?? 'NCBI').toString()}',
          publishedAt: _parseDate(publishedLabel),
          publishedLabel: publishedLabel,
          retrievedAt: retrievedAt,
          summary: _clip(
            authors.isEmpty ? '' : 'Authors: ${authors.join(', ')}.',
            300,
          ),
          kind: 'research',
        ),
      );
    }
    return sources;
  }

  // ------------------------------------------------------------------
  // Annotation / coercion helpers
  // ------------------------------------------------------------------

  ToolResult _networkFailure(ToolNetworkException error) => ToolResult.failure(
    '${error.code}: ${error.detail} No external information was retrieved.',
    errorCode: error.code,
  );

  ToolResult _unexpected(Object error) => ToolResult.failure(
    'The internet tool failed: ${_clip(error.toString(), 180)} '
    'No external information was retrieved.',
    errorCode: 'source_unavailable',
  );

  static Map<String, String> _object(Object? raw) {
    if (raw is! Map) return const <String, String>{};
    return raw.map(
      (key, value) => MapEntry(key.toString(), value?.toString() ?? ''),
    );
  }

  static String _string(Map<String, dynamic> args, String key, {required int max}) {
    final value = args[key];
    if (value == null) throw ArgumentError('Missing "$key".');
    final text = value.toString().trim();
    if (text.isEmpty) throw ArgumentError('Missing "$key".');
    return _clip(text, max);
  }

  static String? _optionalString(
    Map<String, dynamic> args,
    String key, {
    required int max,
  }) {
    final value = args[key];
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : _clip(text, max);
  }

  static int _int(
    Map<String, dynamic> args,
    String key, {
    required int fallback,
    required int min,
    required int max,
  }) {
    final value = args[key];
    if (value == null) return fallback;
    final number = value is num
        ? value
        : num.tryParse(value.toString().trim().replaceFirst(RegExp(r'[^0-9-].*'), ''));
    if (number == null) throw ArgumentError('"$key" must be a number.');
    final result = number.round();
    if (result < min || result > max) {
      throw ArgumentError('"$key" must be between $min and $max.');
    }
    return result;
  }

  static String _num(Object? value) {
    if (value == null) return 'n/a';
    if (value is num) {
      return value == value.roundToDouble()
          ? value.round().toString()
          : value.toStringAsFixed(1);
    }
    return value.toString();
  }

  static DateTime? _epoch(Object? seconds) {
    if (seconds == null) return null;
    final value = seconds is num ? seconds : num.tryParse(seconds.toString());
    if (value == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      value.toInt() * 1000,
      isUtc: true,
    );
  }

  static DateTime? _parseDate(String raw) {
    if (raw.isEmpty) return null;
    final direct = DateTime.tryParse(raw);
    if (direct != null) return direct;
    final match = RegExp(r'(\d{4})(?:\s+([A-Za-z]{3}))?(?:\s+(\d{1,2}))?')
        .firstMatch(raw);
    if (match == null) return null;
    const months = {
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };
    final year = int.tryParse(match.group(1) ?? '');
    if (year == null) return null;
    final monthName = match.group(2)?.toLowerCase();
    final month = (monthName == null ? null : months[monthName]) ?? 1;
    final day = int.tryParse(match.group(3) ?? '') ?? 1;
    return DateTime.utc(year, month, day);
  }

  static String _stripHtml(String raw) => _htmlDecode(
    raw
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim(),
  );

  static String _htmlDecode(String raw) => raw
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–');

  /// URL without query/fragment so no token can leak into a tool result.
  static String _safeUrl(Uri uri) =>
      '${uri.scheme}://${uri.host}${uri.path.isEmpty ? '/' : uri.path}';

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}

/// Small extension so call sites read clearly without repeating `toIso8601String`.
extension _InternetTime on DateTime {
  String toUtoffsetIso() => toUtc().toIso8601String();
}

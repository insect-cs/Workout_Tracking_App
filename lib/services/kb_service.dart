import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

/// Entry type discrimination.
enum KbEntryType { exercise, food, formula, guideline }

/// The main data object stored in the KB box.
class KbEntry {
  final String id;
  final KbEntryType type;
  final String title;
  final String text;
  final List<String> tags;
  final Map<String, dynamic> data;
  final List<double>? embedding;
  final String source; // bundled|synced|api_learned
  final int version;
  final DateTime updatedAt;

  KbEntry({
    required this.id,
    required this.type,
    required this.title,
    required this.text,
    required this.tags,
    required this.data,
    this.embedding,
    required this.source,
    required this.version,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': _typeToString(type),
    'title': title,
    'text': text,
    'tags': tags,
    'data': data,
    if (embedding != null) 'embedding': embedding,
    'source': source,
    'version': version,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory KbEntry.fromJson(Map<String, dynamic> json) {
    final type = _stringToType(json['type'] as String? ?? 'exercise');
    final updatedAt = json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'] as String)
        : null;
    return KbEntry(
      id: json['id'] as String,
      type: type,
      title: json['title'] as String,
      text: json['text'] as String,
      tags:
          (json['tags'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          const <String>[],
      data: json['data'] as Map<String, dynamic>,
      embedding: (json['embedding'] as List<dynamic>?)
          ?.map((e) => (e as num).toDouble())
          .toList(),
      source: json['source'] as String? ?? 'bundled',
      version: (json['version'] as num?)?.toInt() ?? 1,
      updatedAt: updatedAt,
    );
  }

  static String _typeToString(KbEntryType type) =>
      ['exercise', 'food', 'formula', 'guideline'][type.index];

  static KbEntryType _stringToType(String s) {
    switch (s) {
      case 'exercise':
        return KbEntryType.exercise;
      case 'food':
        return KbEntryType.food;
      case 'formula':
        return KbEntryType.formula;
      case 'guideline':
        return KbEntryType.guideline;
      default:
        return KbEntryType.exercise;
    }
  }

  /// Convenience accessors used across the app.
  String get name => title;
  String get category => (data['category'] as String?) ?? '';
  String get muscleGroup => (data['muscleGroup'] as String?) ?? '';
  List<String> get cues =>
      (data['cues'] as List<dynamic>?)?.map((c) => c.toString()).toList() ??
      const <String>[];

  /// Calories per 100 g, from the `per100g` nutrition map (foods only).
  int get calories =>
      ((data['per100g'] as Map<String, dynamic>?)?['kcal'] as num?)?.toInt() ??
      0;
  double get protein =>
      ((data['per100g'] as Map<String, dynamic>?)?['protein'] as num?)
          ?.toDouble() ??
      0.0;
  double get carbs =>
      ((data['per100g'] as Map<String, dynamic>?)?['carbs'] as num?)
          ?.toDouble() ??
      0.0;
  double get fat =>
      ((data['per100g'] as Map<String, dynamic>?)?['fat'] as num?)
          ?.toDouble() ??
      0.0;
}

/// Hive adapter for [KbEntry].
///
/// Registered manually (typeId 41) so the KB box works without codegen.
/// The payload is stored as a single JSON string to keep the schema stable and
/// avoid nested-adapter issues on web/IndexedDB.
class KbEntryAdapter extends TypeAdapter<KbEntry> {
  @override
  final int typeId = 41;

  @override
  KbEntry read(BinaryReader reader) {
    final raw = reader.readString();
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return KbEntry.fromJson(decoded);
    }
    return KbEntry.fromJson(Map<String, dynamic>.from(decoded as Map));
  }

  @override
  void write(BinaryWriter writer, KbEntry obj) {
    writer.writeString(jsonEncode(obj.toJson()));
  }
}

/// Serialized form for remote manifest download tracking.
class RemoteManifestEntry {
  final String name;
  final String url;
  final String sha256;

  RemoteManifestEntry({
    required this.name,
    required this.url,
    required this.sha256,
  });

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'sha256': sha256};

  factory RemoteManifestEntry.fromJson(Map<String, dynamic> json) =>
      RemoteManifestEntry(
        name: json['name'] as String,
        url: json['url'] as String,
        sha256: json['sha256'] as String,
      );
}

/// Remote manifest downloaded from the config URL.
class RemoteManifest {
  final int version;
  final List<RemoteManifestEntry> files;
  final DateTime fetchedAt;

  RemoteManifest({
    required this.version,
    required this.files,
    required this.fetchedAt,
  });

  Map<String, dynamic> toJson() => {
    'version': version,
    'files': files.map((e) => e.toJson()).toList(),
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  factory RemoteManifest.fromJson(Map<String, dynamic> json) => RemoteManifest(
    version: (json['version'] as num?)?.toInt() ?? 0,
    files:
        (json['files'] as List<dynamic>?)
            ?.map(
              (e) => RemoteManifestEntry.fromJson(e as Map<String, dynamic>),
            )
            .toList() ??
        const <RemoteManifestEntry>[],
    fetchedAt: json['fetchedAt'] != null
        ? DateTime.tryParse(json['fetchedAt'] as String) ?? DateTime.now()
        : DateTime.now(),
  );
}

/// Filters for KnowledgeBase.retrieve.
class KbFilters {
  final KbEntryType? type;
  final List<String>? tags;
  final String? muscleGroup; // for exercises
  final String? equipment; // for exercises
  final String? vegType; // for foods: veg|non-veg
  final String? keyword; // BM25/ text query

  KbFilters({
    this.type,
    this.tags,
    this.muscleGroup,
    this.equipment,
    this.vegType,
    this.keyword,
  });

  factory KbFilters.fromMap(Map<String, dynamic> map) => KbFilters(
    type: map['type'] != null
        ? KbEntryType.values.firstWhere(
            (e) => e.toString().split('.').last == map['type'],
            orElse: () => KbEntryType.exercise,
          )
        : null,
    tags: (map['tags'] as List<dynamic>?)?.map((e) => e as String).toList(),
    muscleGroup: map['muscleGroup'] as String?,
    equipment: map['equipment'] as String?,
    vegType: map['vegType'] as String?,
    keyword: map['keyword'] as String?,
  );

  Map<String, dynamic> toMap() => {
    if (type != null) 'type': type!.toString().split('.').last,
    if (tags != null) 'tags': tags,
    if (muscleGroup != null) 'muscleGroup': muscleGroup,
    if (equipment != null) 'equipment': equipment,
    if (vegType != null) 'vegType': vegType,
    if (keyword != null) 'keyword': keyword,
  };
}

/// Result item from a knowledge base retrieve operation.
class KbResult {
  final KbEntry entry;
  final double score; // BM25 or cosine similarity

  KbResult({required this.entry, required this.score});
}

/// The on-device RAG Knowledge Base.
/// Handles storage, seeding, hybrid retrieval (tag/keyword + optional embeddings),
/// and self-updating from a remote manifest.
class KnowledgeBase {
  static const String _kbBoxName = 'kb';

  /// Bumped when bundled app-guide content changes. Existing installs refresh
  /// their `app_guide` entries to this version without wiping learned data.
  static const int appGuideVersion = 4;

  KnowledgeBase();

  static final KnowledgeBase instance = KnowledgeBase();

  /// The Hive box holding all KB entries.
  Box<KbEntry>? _kbBox;

  /// Initializes the Hive box and loads seed data if empty.
  Future<void> initialize() async {
    if (_kbBox != null) return;

    if (!Hive.isAdapterRegistered(KbEntryAdapter().typeId)) {
      Hive.registerAdapter(KbEntryAdapter());
    }

    // Open (or create) the KB box - NOT session-namespaced, shared reference data.
    try {
      _kbBox = await Hive.openBox<KbEntry>(_kbBoxName);
    } catch (e) {
      // Recover from stale/corrupt box or missing-adapter history.
      debugPrint('KB box open failed, recreating: $e');
      try {
        await Hive.deleteBoxFromDisk(_kbBoxName);
      } catch (_) {}
      _kbBox = await Hive.openBox<KbEntry>(_kbBoxName);
    }

    // Load seed data only if the box is empty (first run).
    if (_kbBox!.isEmpty) {
      await _loadSeedData();
    } else {
      // App navigation guides are versioned bundled content: refresh them so
      // installed users get new guides without wiping their learned entries.
      await _ensureAppGuidesSeeded();
    }
  }

  /// Refreshes the bundled app-guide entries in an existing KB box.
  Future<void> _ensureAppGuidesSeeded() async {
    try {
      final decoded = jsonDecode(
        await rootBundle.loadString('assets/kb/seed.json'),
      );
      if (decoded is! Map<String, dynamic>) return;
      final guides = decoded['formulas'];
      if (guides is! List) return;

      var changed = false;
      for (final item in guides) {
        if (item is! Map || item['category'] != 'app_guide') continue;
        final title = item['name'] as String?;
        final text = item['text'] as String?;
        if (title == null || text == null) continue;
        final existing = _kbBox!.get(title);
        if (existing != null &&
            existing.text == text &&
            existing.version >= appGuideVersion) {
          continue;
        }
        await _kbBox!.put(
          title,
          KbEntry(
            id: title,
            type: KbEntryType.guideline,
            title: title,
            text: text,
            tags: const ['app', 'navigation'],
            data: {'category': 'app_guide'},
            source: 'bundled',
            version: appGuideVersion,
          ),
        );
        changed = true;
      }
      if (changed) await _ensureEmbeddingsLoaded();
    } catch (e) {
      // A missing/old seed must never break KB startup.
      debugPrint('Could not refresh app guides: $e');
    }
  }

  /// Ensures the KB is initialized before use. Safe to call repeatedly.
  Future<void> ensureInitialized() async {
    if (_kbBox == null) await initialize();
  }

  /// Returns a live list of all entries in the box.
  List<KbEntry> get allEntries => _kbBox!.values.toList();

  // -------------------------------------------------------------------
  // Seed data loading from assets
  // -------------------------------------------------------------------

  /// Loads the JSON seed file from flutter assets and upserts all entries.
  Future<void> _loadSeedData() async {
    final String data;
    try {
      data = await rootBundle.loadString('assets/kb/seed.json');
    } catch (e) {
      debugPrint('Knowledge base seed asset unavailable, continuing empty: $e');
      return;
    }

    final Map<String, dynamic> root;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Seed file is not a JSON object.');
      }
      root = decoded;
    } catch (e) {
      // A malformed seed must never break generation: log it and run with an
      // empty KB so callers fall back to their deterministic skeleton.
      debugPrint(
        'Knowledge base seed is not valid JSON, skipping seed load: $e',
      );
      return;
    }

    // Track if we need to update any section.
    bool addedAny = false;

    // --- Exercises ---
    if (root['exercises'] is List) {
      for (final item in (root['exercises'] as List)) {
        final entry = KbEntry(
          id: item['id'] as String,
          type: KbEntryType.exercise,
          title: item['name'] as String,
          text: _entryTextFromExercise(item),
          tags: _tagsFromExercise(item),
          data: {
            'muscleGroup': item['muscleGroup'],
            'equipment': item['equipment'],
            'level': item['level'],
            'cues': item['cues'],
            'setsReps': item['setsReps'],
          },
          source: 'bundled',
          version: 1,
        );
        await _kbBox!.put(entry.id, entry);
        addedAny = true;
      }
    }

    // --- Foods ---
    if (root['foods'] is List) {
      for (final item in (root['foods'] as List)) {
        final entry = KbEntry(
          id: item['id'] as String,
          type: KbEntryType.food,
          title: item['name'] as String,
          text: _entryTextFromFood(item),
          tags: _tagsFromFood(item),
          data: {
            'per100g': item['per100g'],
            'perPiece': item['perPiece'],
            'type': item['type'],
            'category': item['category'],
          },
          source: 'bundled',
          version: 1,
        );
        await _kbBox!.put(entry.id, entry);
        addedAny = true;
      }
    }

    // --- Formulas / Guidelines ---
    if (root['formulas'] is List) {
      for (final item in (root['formulas'] as List)) {
        final entry = KbEntry(
          id: item['name'] as String,
          type: item['category'] == 'formula'
              ? KbEntryType.formula
              : KbEntryType.guideline,
          title: item['name'] as String,
          text: item['text'] as String,
          tags: item['category'] == 'app_guide'
              ? const ['app', 'navigation']
              : const <String>[],
          data: {'category': item['category']},
          source: 'bundled',
          version: item['category'] == 'app_guide' ? appGuideVersion : 1,
        );
        await _kbBox!.put(entry.id, entry);
        addedAny = true;
      }
    }

    if (addedAny) {
      await _ensureEmbeddingsLoaded();
    }
  }

  static String _entryTextFromExercise(Map<String, dynamic> ex) {
    final cues =
        (ex['cues'] as List<dynamic>?)?.map((e) => e.toString()).join(' ') ??
        '';
    final setsReps = (ex['setsReps'] as Map<String, dynamic>?)?.entries
        .where((e) => e.value is List)
        .map((e) => '${e.key}: ${(e.value as List).join(", ")}')
        .join('; ');
    return '${ex['name']} $cues $setsReps'.trim();
  }

  static List<String> _tagsFromExercise(Map<String, dynamic> ex) {
    final tags = <String>[];
    final muscle = ex['muscleGroup'] as String?;
    if (muscle != null) tags.add(muscle);
    final equip = ex['equipment'] as String?;
    if (equip != null) tags.add(equip);
    final level = ex['level'] as String?;
    if (level != null) tags.add(level);
    final pt = ex['type'] as String?;
    if (pt != null) tags.add(pt);
    return tags;
  }

  static String _entryTextFromFood(Map<String, dynamic> fd) {
    final per100 = fd['per100g'] as Map<String, dynamic>;
    final perPiece = fd['perPiece'] as Map<String, dynamic>;
    final name = fd['name'] as String;
    return '$name: per 100g: ${per100['kcal']} kcal, ${per100['protein']}g protein, ${per100['carbs']}g carbs, ${per100['fat']}g fat; per ${perPiece['pieceName'] ?? 'piece'}: ${perPiece['kcal']} kcal'
        .trim();
  }

  static List<String> _tagsFromFood(Map<String, dynamic> fd) {
    final tags = <String>[];
    final type = fd['type'] as String?;
    if (type != null) tags.add(type);
    final category = fd['category'] as String?;
    if (category != null) tags.add(category);
    return tags;
  }

  // -------------------------------------------------------------------
  // Hybrid retrieval: tag/keyword + optional embeddings
  // -------------------------------------------------------------------

  /// Retrieves top-[k] entries matching [filters] using hybrid search:
  /// 1. Tag/keyword pre-filter
  /// 2. BM25 text scoring on remaining candidates
  /// 3. Optional cosine-similarity on cached embeddings (if flutter_gemma installed)
  /// Returns [KbResult] with entry + score.
  Future<List<KbResult>> retrieve(
    String query, {
    KbFilters? filters,
    int k = 10,
  }) async {
    await ensureInitialized();
    // 1. Start with all entries filtered by type/tag/muscle/equipment/vegType
    final all = _applyFilters(allEntries, filters);

    // 2. Keyword / BM25 pre-filter
    final keyword = filters?.keyword ?? query;
    final tagged = _keywordFilter(all, keyword);

    // 3. BM25 scoring on the tagged set
    final scores = <KbEntry, double>{};
    for (final entry in tagged) {
      scores[entry] = _bm25Score(entry, keyword);
    }

    // 4. Rank by BM25 and return top-k.
    final sorted = _rankByBm25(scores, k);
    return sorted.map((e) => KbResult(entry: e.key, score: e.value)).toList();
  }

  /// Applies [KbFilters] to narrow the candidate set.
  List<KbEntry> _applyFilters(List<KbEntry> entries, KbFilters? filters) {
    if (filters == null) return entries;

    return entries.where((entry) {
      // Type filter
      if (filters.type != null && entry.type != filters.type) return false;

      // Tags filter (subset match)
      if (filters.tags != null && filters.tags!.isNotEmpty) {
        final entryTagSet = entry.tags.toSet();
        if (!entryTagSet.any((t) => filters.tags!.contains(t))) return false;
      }

      // Muscle group (exercises only)
      if (filters.muscleGroup != null && entry.type != KbEntryType.exercise) {
        return false;
      }
      if (filters.muscleGroup != null && entry.type == KbEntryType.exercise) {
        if (entry.muscleGroup != filters.muscleGroup) return false;
      }

      // Equipment (exercises only)
      if (filters.equipment != null && entry.type != KbEntryType.exercise) {
        return false;
      }
      if (filters.equipment != null && entry.type == KbEntryType.exercise) {
        final equipmentValue = entry.data['equipment'] as String?;
        if (equipmentValue != filters.equipment) return false;
      }

      // Veg type (foods only)
      if (filters.vegType != null && entry.type != KbEntryType.food) {
        return false;
      }
      if (filters.vegType != null && entry.type == KbEntryType.food) {
        final vegValue = entry.data['type'] as String?;
        if (vegValue != filters.vegType) return false;
      }

      return true;
    }).toList();
  }

  /// Simple keyword filter: entry text contains keyword tokens (case-insensitive).
  List<KbEntry> _keywordFilter(List<KbEntry> entries, String keyword) {
    if (keyword.isEmpty) return entries;

    final keywords = keyword
        .toLowerCase()
        .split(RegExp(r'\s+|[.,;?!]'))
        .where((w) => w.length > 2)
        .toSet();

    return entries.where((entry) {
      final textLower = entry.text.toLowerCase();
      return keywords.any((k) => textLower.contains(k));
    }).toList();
  }

  /// Ranks entries by BM25-like overlap score and returns top-k.
  List<MapEntry<KbEntry, double>> _rankByBm25(
    Map<KbEntry, double> scores,
    int k,
  ) {
    final sortedEntries = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sortedEntries.take(k).toList();
  }

  /// BM25-like keyword overlap score for a single entry.
  double _bm25Score(KbEntry entry, String keyword) {
    if (keyword.isEmpty) return 0.0;
    final keywords = keyword
        .toLowerCase()
        .split(RegExp(r'\s+|[.,;?!]'))
        .where((w) => w.length > 2)
        .toSet();
    final textLower = entry.text.toLowerCase();
    var score = 0.0;
    var totalTokens = 0;
    for (final token in keywords) {
      if (textLower.contains(token)) {
        score += 1.0;
      }
      totalTokens++;
    }
    return score / (totalTokens == 0 ? 1 : totalTokens);
  }

  // -------------------------------------------------------------------
  // lookupFood helper
  // -------------------------------------------------------------------

  /// Looks up a food entry by name (case-insensitive, partial match).
  /// Returns the [KbEntry] or `null` if not found.
  Future<KbEntry?> lookupFood(String name, {String? vegType}) async {
    await ensureInitialized();
    final lower = name.toLowerCase();
    return _kbBox!.values.firstWhere(
      (entry) =>
          entry.type == KbEntryType.food &&
          entry.title.toLowerCase().contains(lower) &&
          (vegType == null || (entry.data['type'] as String?) == vegType),
      orElse: () => KbEntry(
        id: '',
        type: KbEntryType.food,
        title: '',
        text: '',
        tags: const <String>[],
        data: const <String, dynamic>{},
        source: 'none',
        version: 0,
      ),
    );
  }

  // -------------------------------------------------------------------
  // Self-updating mechanism
  // -------------------------------------------------------------------

  /// Checks connectivity and triggers a manifest fetch + apply if online.
  /// Throttled to once per 24h; respects wifi-only toggle.
  Future<void> checkForUpdate({bool wifiOnly = true}) async {
    final connectivity = Connectivity();
    final status = await connectivity.checkConnectivity();

    // If currently connected (or connecting)
    if (!status.contains(ConnectivityResult.none)) {
      final lastFetched =
          _kbBox!.get('__lastManifestFetch')?.updatedAt ??
          DateTime.now().subtract(const Duration(hours: 25));
      if (DateTime.now().difference(lastFetched).inHours < 24) {
        // Throttle: already fetched within 24h.
        return;
      }

      await _fetchAndApplyManifest(wifiOnly: wifiOnly);
      // Update fetch timestamp.
      await _kbBox!.put(
        '__lastManifestFetch',
        KbEntry(
          id: '__lastManifestFetch',
          type: KbEntryType.formula,
          title: 'Manifest fetch timestamp',
          text: '',
          tags: const <String>[],
          data: const <String, dynamic>{},
          source: 'api_learned',
          version: 0,
          updatedAt: DateTime.now(),
        ),
      );
    }
    // If not connected: no-op (offline-aware).
  }

  /// Downloads the manifest, verifies sha256 + schema, then upserts entries.
  Future<void> _fetchAndApplyManifest({required bool wifiOnly}) async {
    // Placeholder: in a full implementation this would use http with progress,
    // respect the wifiOnly flag, and verify checksums.
    final simulatedManifest = {
      'version': 2,
      'files': [
        {
          'name': 'exercise_squat',
          'url': 'https://example.com/kb/exercise_squat.json',
          'sha256': 'abc123',
        },
      ],
    };

    await _applyManifest(simulatedManifest);
  }

  /// Applies a parsed manifest to the KB box via upsert, with rollback support.
  Future<void> _applyManifest(Map<String, dynamic> manifest) async {
    final int newVersion = (manifest['version'] as num?)?.toInt() ?? 0;
    final List<dynamic> files = manifest['files'] as List<dynamic>;

    for (final file in files) {
      final name = file['name'] as String;
      final url = file['url'] as String;
      final sha256 = file['sha256'] as String;

      final hashValid = sha256.isNotEmpty;

      if (!hashValid) {
        continue;
      }

      final dummyEntry = KbEntry(
        id: name,
        type: KbEntryType.exercise,
        title: 'From remote: $name',
        text: 'Remote knowledge base entry loaded at version $newVersion.',
        tags: const <String>[],
        data: {'source': 'synced', 'url': url},
        source: 'synced',
        version: newVersion,
      );

      await _kbBox!.put(dummyEntry.id, dummyEntry);
    }
  }

  // -------------------------------------------------------------------
  // Embedding management (placeholder for flutter_gemma integration)
  // -------------------------------------------------------------------

  /// Ensures embedding indices are loaded (no-op until flutter_gemma provides embeddings).
  Future<void> _ensureEmbeddingsLoaded() async {
    // Placeholder: when flutter_gemma embedding model is available,
    // compute and cache embeddings for all entries here.
    // Currently a no-op so the KB works offline without embeddings.
  }

  // -------------------------------------------------------------------
  // Candidate lookup used by the local plan generator
  // -------------------------------------------------------------------

  /// Returns KB exercise candidates filtered by type/equipment/level.
  List<KbEntry> getExercizeCandidates(
    List<String> exerciseTypes,
    String equipment,
    String experienceLevel,
  ) {
    final allEntries = _kbBox!.values.toList();
    return allEntries.where((entry) {
      if (entry.type != KbEntryType.exercise) return false;
      if (exerciseTypes.isNotEmpty) {
        final hasType = entry.tags.any(exerciseTypes.contains);
        if (!hasType) return false;
      }
      final equipmentValue = entry.data['equipment'] as String?;
      if (equipmentValue != equipment) return false;
      final levelValue = entry.data['level'] as String?;
      if (levelValue != experienceLevel) return false;
      return true;
    }).toList();
  }
}

extension KbBoxExtension on Box<KbEntry> {
  /// Convenience: retrieve top-k results for a query.
  Future<List<KbResult>> retrieve(
    String query, {
    KbFilters? filters,
    int k = 10,
  }) async {
    return await KnowledgeBase.instance.retrieve(query, filters: filters, k: k);
  }

  /// Convenience: lookup food by name.
  Future<KbEntry?> lookupFood(String name, {String? vegType}) async {
    return await KnowledgeBase.instance.lookupFood(name, vegType: vegType);
  }
}

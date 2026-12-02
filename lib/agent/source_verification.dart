import 'tool_network.dart';
import 'tool_source.dart';

/// Trust tier of a source's publisher/host. Higher tiers are preferred for
/// health-related claims, but trust is necessary, not sufficient, for
/// `verified`.
enum SourceTier { government, scientific, health, community, unknown }

/// Provenance of a fact. Retrieved content is not the same as model-generated
/// explanation; the model is told which is which.
enum SourceProvenance { retrieved, aiGenerated }

/// Registry of approved domains and preferred (trusted) source hosts.
///
/// Approval (may be retrieved) is separate from trust tier (preferred for
/// claims). A domain can be approved but only `community`/`unknown` tier.
class TrustedSourceRegistry {
  const TrustedSourceRegistry({Set<String>? extraTrustedHosts})
    : _extra = extraTrustedHosts ?? const <String>{};

  final Set<String> _extra;

  static const Set<String> trustedHosts = {
    // Government / regulatory
    'usda.gov',
    'fdc.nal.usda.gov',
    'api.nal.usda.gov',
    'nih.gov',
    'ncbi.nlm.nih.gov',
    'cdc.gov',
    'fda.gov',
    'europa.eu',
    // Established scientific
    'pubmed.ncbi.nlm.nih.gov',
    'cochrane.org',
    'nature.com',
    'sciencedirect.com',
    // Recognized health organizations
    'who.int',
    'nhs.uk',
    'mayoclinic.org',
    'hopkinsmedicine.org',
    'heart.org',
  };

  bool isApproved(String host, {required ToolNetworkPolicy policy}) =>
      policy.isHostAllowed(host);

  SourceTier tierFor(String url) {
    final host = _host(url);
    if (host.isEmpty) return SourceTier.unknown;
    if (_extra.contains(host) || trustedHosts.contains(host) ||
        trustedHosts.any((trusted) => host.endsWith('.$trusted'))) {
      if (_isScientific(host)) return SourceTier.scientific;
      if (_isGovernment(host)) return SourceTier.government;
      return SourceTier.health;
    }
    if (host.endsWith('.gov') || host.endsWith('.gov.uk')) {
      return SourceTier.government;
    }
    if (host.endsWith('.edu') || host.endsWith('.ac.uk')) {
      return SourceTier.scientific;
    }
    if (host.contains('wikipedia.org')) return SourceTier.community;
    return SourceTier.unknown;
  }

  bool _isGovernment(String host) =>
      host.endsWith('.gov') ||
      host.endsWith('.gov.uk') ||
      host.endsWith('.europa.eu') ||
      host == 'usda.gov' ||
      host == 'fdc.nal.usda.gov' ||
      host == 'api.nal.usda.gov' ||
      host == 'cdc.gov' ||
      host == 'fda.gov' ||
      host == 'nih.gov' ||
      host == 'ncbi.nlm.nih.gov';

  bool _isScientific(String host) =>
      host == 'pubmed.ncbi.nlm.nih.gov' ||
      host == 'cochrane.org' ||
      host == 'nature.com' ||
      host == 'sciencedirect.com' ||
      host.endsWith('.edu') ||
      host.endsWith('.ac.uk');

  static String _host(String url) => Uri.tryParse(url)?.host.toLowerCase() ?? '';
}

/// Outcome of source verification. Honest by construction: `verified` requires
/// structural validity + relevance + an approved, trusted source; search
/// results alone are not verification.
class SourceVerification {
  const SourceVerification({
    required this.status,
    required this.structurallyValid,
    required this.relevant,
    required this.sourceApproved,
    required this.trustedTier,
    required this.independentSources,
    required this.outdated,
    required this.conflicting,
    required this.dateKnown,
    this.notes = const <String>[],
  });

  final String status;
  final bool structurallyValid;
  final bool relevant;
  final bool sourceApproved;
  final SourceTier trustedTier;
  final int independentSources;
  final bool outdated;
  final bool conflicting;
  final bool dateKnown;
  final List<String> notes;

  Map<String, dynamic> toJson() => {
    'status': status,
    'structurallyValid': structurallyValid,
    'relevant': relevant,
    'sourceApproved': sourceApproved,
    'trustedTier': trustedTier.name,
    'independentSources': independentSources,
    'outdated': outdated,
    'conflicting': conflicting,
    'dateKnown': dateKnown,
    'notes': notes,
  };
}

/// Verifies retrieved sources. Purely deterministic and honest: it never
/// upgrades a source to `verified` just because it was returned by a search.
class SourceVerifier {
  SourceVerifier({
    TrustedSourceRegistry? registry,
    ToolNetworkPolicy? policy,
    Duration? maxAge,
    this.healthMaxAge,
    DateTime Function()? now,
  }) : registry = registry ?? const TrustedSourceRegistry(),
       policy = policy ?? ToolNetworkPolicy(),
       maxAge = maxAge ?? const Duration(days: 365 * 5),
       now = now ?? DateTime.now;

  final TrustedSourceRegistry registry;
  final ToolNetworkPolicy policy;
  final Duration maxAge;

  /// Tighter recency window for time-sensitive health/nutrition data.
  final Duration? healthMaxAge;
  final DateTime Function() now;

  static const int minIndependentSourcesForHealth = 2;

  SourceVerification verify({
    required String query,
    required List<SourceAttribution> sources,
    bool healthClaim = false,
    bool local = false,
  }) {
    if (local) {
      return SourceVerification(
        status: 'local_source',
        structurallyValid: sources.every(_structurallyValid),
        relevant: true,
        sourceApproved: true,
        trustedTier: SourceTier.unknown,
        independentSources: sources.length,
        outdated: false,
        conflicting: false,
        dateKnown: true,
        notes: const ['Device-local source.'],
      );
    }

    if (sources.isEmpty) {
      return const SourceVerification(
        status: 'unavailable',
        structurallyValid: false,
        relevant: false,
        sourceApproved: false,
        trustedTier: SourceTier.unknown,
        independentSources: 0,
        outdated: false,
        conflicting: false,
        dateKnown: false,
        notes: ['No source data was retrieved.'],
      );
    }

    final notes = <String>[];
    final structurallyValid = sources.every(_structurallyValid);
    if (!structurallyValid) notes.add('Some sources failed structure checks.');

    final relevant = sources.any((source) => _relevant(query, source));
    if (!relevant) notes.add('No source clearly matches the query.');

    final sourceApproved = sources.every((source) {
      if (source.url.isEmpty) return true;
      return registry.isApproved(source.domain, policy: policy);
    });
    if (!sourceApproved) notes.add('A source host is not on the allowlist.');

    final trusted = sources.any(
      (source) =>
          registry.tierFor(source.url) == SourceTier.government ||
          registry.tierFor(source.url) == SourceTier.scientific ||
          registry.tierFor(source.url) == SourceTier.health,
    );

    final independentSources = sources
        .map((source) => source.domain)
        .where((domain) => domain != 'local')
        .toSet()
        .length;

    final recency = healthClaim && healthMaxAge != null
        ? healthMaxAge!
        : maxAge;
    final dateKnown = sources.any((source) => source.publishedAt != null);
    final outdated = sources.every((source) =>
        source.publishedAt != null &&
        now().difference(source.publishedAt!) > recency);
    if (outdated) notes.add('Sources appear outdated.');
    if (!dateKnown) notes.add('Publication date unknown.');

    final conflicting = _detectConflict(sources);
    if (conflicting) notes.add('Sources conflict.');

    String status;
    if (!structurallyValid) {
      status = 'unsupported';
    } else if (!relevant) {
      status = 'unverified';
    } else if (!sourceApproved) {
      status = 'unverified';
    } else if (outdated) {
      status = 'outdated';
    } else if (conflicting) {
      status = 'conflicting';
    } else if (healthClaim && independentSources < minIndependentSourcesForHealth) {
      status = trusted ? 'single_source' : 'unverified';
    } else if (trusted) {
      status = 'verified';
    } else {
      status = 'retrieved';
    }

    return SourceVerification(
      status: status,
      structurallyValid: structurallyValid,
      relevant: relevant,
      sourceApproved: sourceApproved,
      trustedTier: _highestTier(sources),
      independentSources: independentSources,
      outdated: outdated,
      conflicting: conflicting,
      dateKnown: dateKnown,
      notes: notes,
    );
  }

  static bool _structurallyValid(SourceAttribution source) {
    if (source.publisher.trim().isEmpty) return false;
    if (source.title.trim().isEmpty) return false;
    if (source.url.isEmpty) return true; // local KB
    final uri = Uri.tryParse(source.url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.isEmpty) return false;
    // retrievedAt is required; publishedAt may be unknown.
    return true;
  }

  static bool _relevant(String query, SourceAttribution source) {
    final q = _tokens(query);
    if (q.isEmpty) return true;
    final haystack = '${source.title} ${source.summary} ${source.publisher}'
        .toLowerCase();
    final matches = q.where(haystack.contains).length;
    return matches >= 1; // conservative: no match -> not relevant
  }

  static Set<String> _tokens(String text) => text
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((word) => word.length > 2)
      .toSet();

  /// Lightweight conflict detection: same title with different numeric claims.
  static bool _detectConflict(List<SourceAttribution> sources) {
    final byTitle = <String, Set<String>>{};
    for (final source in sources) {
      final title = source.title.toLowerCase().trim();
      if (title.isEmpty) continue;
      final numbers = RegExp(r'\d+(?:\.\d+)?')
          .allMatches(source.summary)
          .map((match) => match.group(0)!)
          .toSet();
      final bucket = byTitle.putIfAbsent(title, () => <String>{});
      bucket.addAll(numbers);
    }
    return byTitle.values.any((numbers) => numbers.length > 1);
  }

  SourceTier _highestTier(List<SourceAttribution> sources) {
    var best = SourceTier.unknown;
    for (final source in sources) {
      final tier = registry.tierFor(source.url);
      if (tier.index < best.index) best = tier;
    }
    return best;
  }

  /// Tools whose output is inherently health/nutrition-related.
  static bool isHealthTool(String toolName) {
    const healthTools = {
      'nutrition_lookup',
      'usda_fdc_lookup',
      'calculate_bmr',
      'calculate_tdee',
      'calculate_calories',
      'calculate_protein',
      'analyze_nutrition',
    };
    return healthTools.contains(toolName);
  }

  /// Heuristic: is this query a health/medical/nutrition claim where multiple
  /// independent sources are preferred?
  static bool isHealthClaim(String query) {
    final lower = query.toLowerCase();
    const keywords = [
      'protein', 'calorie', 'nutrition', 'diet', 'weight', 'fat', 'muscle',
      'supplement', 'vitamin', 'mineral', 'disease', 'treat', 'medical',
      'health', 'dosage', 'dose', 'drug', 'bmr', 'tdee', 'exercise', 'workout',
    ];
    return keywords.any(lower.contains);
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/source_verification.dart';
import 'package:workout_app/agent/tool_network.dart';
import 'package:workout_app/agent/tool_source.dart';

SourceAttribution source(
  String url, {
  String title = 'Protein intake for resistance training',
  String publisher = 'PubMed',
  DateTime? publishedAt,
  String summary = 'Protein intake for resistance training increases muscle.',
}) => SourceAttribution(
  title: title,
  url: url,
  publisher: publisher,
  publishedAt: publishedAt ?? DateTime.utc(2024, 1, 1),
  retrievedAt: DateTime.utc(2026, 1, 1),
  summary: summary,
);

void main() {
  final verifier = SourceVerifier(now: () => DateTime.utc(2026, 1, 1));

  test('approved domain registry prefers trusted tiers', () {
    const registry = TrustedSourceRegistry();
    expect(
      registry.tierFor('https://pubmed.ncbi.nlm.nih.gov/1/'),
      SourceTier.scientific,
    );
    expect(registry.tierFor('https://www.who.int/x'), SourceTier.health);
    expect(
      registry.tierFor('https://www.nhs.uk/conditions/x'),
      SourceTier.health,
    );
    expect(
      registry.tierFor('https://fdc.nal.usda.gov/fdc-app.html#/1'),
      SourceTier.government,
    );
    expect(registry.tierFor('https://usda.gov/x'), SourceTier.government);
    expect(registry.tierFor('https://random.example/x'), SourceTier.unknown);
  });

  test('search result alone is not verified', () {
    final result = verifier.verify(
      query: 'protein resistance training',
      sources: [source('https://random.example/x', publisher: 'Random Site')],
    );
    expect(result.status, 'unverified');
    expect(result.structurallyValid, isTrue);
    expect(result.trustedTier, SourceTier.unknown);
  });

  test('single trusted source for a health claim is single_source, not verified',
      () {
    final result = verifier.verify(
      query: 'protein resistance training',
      sources: [source('https://pubmed.ncbi.nlm.nih.gov/1/')],
      healthClaim: true,
    );
    expect(result.status, 'single_source');
    expect(result.independentSources, 1);
  });

  test('multiple independent trusted sources verify a health claim', () {
    final result = verifier.verify(
      query: 'protein resistance training',
      sources: [
        source('https://pubmed.ncbi.nlm.nih.gov/1/'),
        source('https://www.who.int/x', publisher: 'WHO'),
      ],
      healthClaim: true,
    );
    expect(result.status, 'verified');
    expect(result.independentSources, 2);
  });

  test('unsupported structure, outdated, conflicting are reported honestly', () {
    // Unsupported: missing publisher.
    expect(
      verifier
          .verify(
            query: 'protein',
            sources: [
              source('https://pubmed.ncbi.nlm.nih.gov/1/', publisher: ''),
            ],
          )
          .status,
      'unsupported',
    );

    // Outdated: old publication date.
    expect(
      verifier
          .verify(
            query: 'protein',
            sources: [
              source(
                'https://pubmed.ncbi.nlm.nih.gov/1/',
                publishedAt: DateTime.utc(1990, 1, 1),
              ),
            ],
          )
          .status,
      'outdated',
    );

    // Conflicting numeric claims under the same title.
    final conflicting = verifier.verify(
      query: 'protein',
      sources: [
        source(
          'https://pubmed.ncbi.nlm.nih.gov/1/',
          title: 'Protein study',
          summary: 'Protein 20 g recommended.',
        ),
        source(
          'https://www.who.int/x',
          publisher: 'WHO',
          title: 'Protein study',
          summary: 'Protein 40 g recommended.',
        ),
      ],
    );
    expect(conflicting.conflicting, isTrue);
  });

  test('unavailable when no sources', () {
    expect(
      verifier.verify(query: 'protein', sources: []).status,
      'unavailable',
    );
  });

  test('local sources are labelled local_source', () {
    final result = verifier.verify(
      query: 'squat',
      sources: [
        SourceAttribution(
          title: 'Squat',
          publisher: 'Workout Tracking knowledge base',
          retrievedAt: DateTime.utc(2026, 1, 1),
        ),
      ],
      local: true,
    );
    expect(result.status, 'local_source');
  });

  test('health claim detection', () {
    expect(SourceVerifier.isHealthClaim('how much protein'), isTrue);
    expect(SourceVerifier.isHealthClaim('calorie target'), isTrue);
    expect(SourceVerifier.isHealthClaim('what time is it'), isFalse);
  });

  test('approved domains include USDA FDC, PubMed, WHO, NHS', () {
    final policy = ToolNetworkPolicy();
    for (final host in [
      'fdc.nal.usda.gov',
      'api.nal.usda.gov',
      'pubmed.ncbi.nlm.nih.gov',
      'who.int',
      'nhs.uk',
    ]) {
      expect(policy.isHostAllowed(host), isTrue, reason: host);
    }
  });
}

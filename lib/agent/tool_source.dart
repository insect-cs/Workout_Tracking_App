import 'dart:convert';

/// Verifiable attribution attached to a tool result.
///
/// Every internet tool must return at least one of these (or an explicit
/// "source unavailable" error). Local tools may attach attribution to bundled
/// knowledge-base entries so the model can tell where a fact came from.
///
/// A source is only accepted when:
///  - [url] is either empty (device-local knowledge) or a syntactically valid
///    `https://` URL,
///  - [publisher] is non-empty,
///  - [retrievedAt] is present.
/// [publishedAt] is optional; when the provider only exposes a fuzzy date it
/// is preserved verbatim in [publishedLabel].
class SourceAttribution {
  const SourceAttribution({
    required this.title,
    this.url = '',
    required this.publisher,
    this.publishedAt,
    this.publishedLabel = '',
    required this.retrievedAt,
    this.summary = '',
    this.kind = 'web',
    this.provenance = 'retrieved',
  });

  final String title;
  final String url;
  final String publisher;
  final DateTime? publishedAt;

  /// Original date text from the provider, e.g. `2024 Mar 12`.
  final String publishedLabel;

  /// UTC-equivalent instant at which the source was fetched.
  final DateTime retrievedAt;

  final String summary;

  /// `web`, `nutrition`, `exercise`, `research`, `knowledge_base`, ...
  final String kind;

  /// `retrieved` (from a source) vs `aiGenerated`. Only `retrieved` facts are
  /// sources; model explanation is not attributed to a source.
  final String provenance;

  /// `retrieved` (from a source) vs `aiGenerated`. Only `retrieved` facts are
  /// sources; model explanation is not attributed to a source.

  bool get isLocal => url.isEmpty;

  /// Host for web sources, otherwise `local`.
  String get domain {
    if (url.isEmpty) return 'local';
    final uri = Uri.tryParse(url);
    return uri?.host ?? 'unknown';
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'publisher': publisher,
        if (publishedAt != null) 'publishedAt': publishedAt!.toIso8601String(),
        if (publishedLabel.isNotEmpty) 'publishedLabel': publishedLabel,
        'retrievedAt': retrievedAt.toIso8601String(),
        'summary': summary,
        'kind': kind,
        'provenance': provenance,
      };

  /// Parses persisted/serialized attribution, returning null when the payload
  /// is malformed. Never trust a URL published by a model or a remote page.
  static SourceAttribution? tryFromJson(Map<String, dynamic> json) {
    final publisher = (json['publisher'] as String?)?.trim() ?? '';
    if (publisher.isEmpty) return null;

    final url = (json['url'] as String?)?.trim() ?? '';
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          uri.scheme.toLowerCase() != 'https' ||
          uri.host.isEmpty) {
        return null;
      }
    }

    final retrievedAt = DateTime.tryParse(json['retrievedAt'] as String? ?? '');
    if (retrievedAt == null) return null;

    final publishedAt = DateTime.tryParse(json['publishedAt'] as String? ?? '');

    return SourceAttribution(
      title: _clip((json['title'] as String?)?.trim() ?? 'Untitled source', 160),
      url: url,
      publisher: _clip(publisher, 120),
      publishedAt: publishedAt,
      publishedLabel: _clip(
        (json['publishedLabel'] as String?)?.trim() ?? '',
        60,
      ),
      retrievedAt: retrievedAt,
      summary: _clip((json['summary'] as String?)?.trim() ?? '', 400),
      kind: _clip((json['kind'] as String?)?.trim() ?? 'web', 40),
      provenance: _clip(
        (json['provenance'] as String?)?.trim() ?? 'retrieved',
        24,
      ),
    );
  }

  /// Compact, model-friendly line. Kept deliberately short so a handful of
  /// sources fit inside a small local model's context window.
  String get promptLine {
    final date = publishedAt?.toIso8601String().substring(0, 10);
    final label = date ?? (publishedLabel.isEmpty ? 'date unknown' : publishedLabel);
    final location = url.isEmpty ? 'local knowledge base' : url;
    return '- ${_clip(title, 80)} | ${_clip(publisher, 50)} | $label | '
        '${_clip(location, 140)}';
  }

  static String encodeList(List<SourceAttribution> sources) =>
      jsonEncode(sources.map((source) => source.toJson()).toList());

  static List<SourceAttribution> decodeList(Object? raw) {
    if (raw is String && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      raw = decoded;
    }
    if (raw is! List) return const <SourceAttribution>[];
    final result = <SourceAttribution>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final source = tryFromJson(Map<String, dynamic>.from(item));
      if (source != null) result.add(source);
    }
    return List.unmodifiable(result);
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}

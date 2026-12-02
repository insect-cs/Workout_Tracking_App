import 'dart:convert';

/// Tolerant JSON decoding for model (AI) output.
///
/// Small on-device models routinely emit JSON that is *almost* valid:
/// markdown fences around it, a trailing comma, a `// comment` copied from the
/// prompt example, a literal newline inside a string, curly quotes used as
/// delimiters, a missing comma between properties, or a sentence written after
/// the closing brace. [jsonDecode] rejects all of that with a raw
/// `FormatException: SyntaxError: Expected ',' or '}' after property value ...
/// at position NNNN`, which used to leak straight into the UI.
///
/// Every call site that decodes AI output goes through this class instead, so
/// malformed output degrades into a normal "no result" answer (callers then use
/// their deterministic fallback) instead of an on-screen crash dump.
class AiJson {
  AiJson._();

  /// Decodes the first JSON object found in [raw], repairing common
  /// small-model defects on the way. Returns `null` when nothing decodable can
  /// be extracted — never throws.
  static Map<String, dynamic>? tryDecodeObject(String? raw) {
    final value = tryDecode(raw);
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  /// Decodes the first JSON value found in [raw], or `null`. Never throws.
  static dynamic tryDecode(String? raw) {
    if (raw == null) return null;
    for (final candidate in _candidates(raw)) {
      final decoded = _tryDecode(candidate);
      if (decoded != null) return decoded;
    }
    return null;
  }

  static dynamic _tryDecode(String source) {
    try {
      return jsonDecode(source);
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------
  // Candidate ladder: strict first, then progressively more forgiving.
  // -------------------------------------------------------------------

  static Iterable<String> _candidates(String raw) sync* {
    final text = _stripCodeFences(raw).trim();
    if (text.isEmpty) return;

    // 1. Already-valid output (the overwhelmingly common case).
    yield text;

    // 2. Drop any prose the model wrote around the object.
    final extracted = _firstJsonObject(text) ?? text;
    if (extracted != text) yield extracted;

    // 3. Structural repairs: comments, trailing commas, raw control chars,
    //    truncated output, missing commas between properties.
    final repaired = _repair(extracted);
    if (repaired != extracted) yield repaired;

    // 4. Same, plus curly (“ ”) quotes used as delimiters.
    final straightQuotes = _repair(_normalizeSmartQuotes(extracted));
    if (straightQuotes != repaired) yield straightQuotes;

    // 5. Same, plus single-quoted strings - only attempted when the payload
    //    contains no double quotes at all, so apostrophes in normal strings
    //    can never be mangled into a false repair.
    if (!extracted.contains('"')) {
      final singleQuoted = _repair(_singleQuotesToDouble(extracted));
      if (singleQuoted != straightQuotes) yield singleQuoted;
    }
  }

  static String _repair(String source) {
    var text = _stripComments(source);
    text = _repairTrailingCommas(text);
    text = _escapeRawControlChars(text);
    text = _closeTruncatedObject(text);
    text = _repairMissingCommas(text);
    return text;
  }

  // -------------------------------------------------------------------
  // Individual repairs
  // -------------------------------------------------------------------

  /// Removes ``` fences (```json ... ```) that wrap the payload.
  static String _stripCodeFences(String text) {
    var out = text.trim();
    final fence = RegExp(r'^```[a-zA-Z0-9]*\r?\n?');
    if (fence.hasMatch(out)) {
      out = out.replaceFirst(fence, '');
      out = out.replaceFirst(RegExp(r'\r?\n?```\s*$'), '');
    }
    // Fences can also appear in the middle when the model reopened one.
    if (out.contains('```')) {
      out = out.replaceAll('```', '');
    }
    return out.trim();
  }

  /// Returns the first balanced `{...}` region, honouring string literals and
  /// escape sequences. Returns null when the text has no `{`.
  static String? _firstJsonObject(String text) {
    final start = text.indexOf('{');
    if (start < 0) return null;

    var depth = 0;
    var inString = false;
    var escaped = false;

    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return text.substring(start, i + 1);
      }
    }
    // Unbalanced (truncated) - hand back everything from the opening brace and
    // let the truncation repair try to close it.
    return text.substring(start);
  }

  /// Removes `//` line comments and `/* ... */` block comments that appear
  /// outside of string literals. Models copy these from prompt examples such as
  /// `{"name": "Fibre", ...}  // optional`, which is one of the exact causes of
  /// `Expected ',' or '}' after property value`.
  static String _stripComments(String text) {
    final buffer = StringBuffer();
    var inString = false;
    var escaped = false;

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        buffer.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }

      if (ch == '"') {
        inString = true;
        buffer.write(ch);
      } else if (ch == '/' && i + 1 < text.length && text[i + 1] == '/') {
        while (i < text.length && text[i] != '\n' && text[i] != '\r') {
          i++;
        }
        if (i < text.length) buffer.write('\n');
      } else if (ch == '/' && i + 1 < text.length && text[i + 1] == '*') {
        i += 2;
        while (i + 1 < text.length && !(text[i] == '*' && text[i + 1] == '/')) {
          i++;
        }
        i++; // skip the closing '/'
        buffer.write(' ');
      } else {
        buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  /// Removes commas that directly precede `}` or `]`.
  static String _repairTrailingCommas(String text) =>
      text.replaceAll(RegExp(r',\s*([}\]])'), r'$1');

  /// Escapes raw newlines/tabs/CRs that occur inside string literals - a very
  /// common defect when a model writes multi-line coaching notes.
  static String _escapeRawControlChars(String text) {
    final buffer = StringBuffer();
    var inString = false;
    var escaped = false;

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
          buffer.write(ch);
        } else if (ch == r'\') {
          escaped = true;
          buffer.write(ch);
        } else if (ch == '"') {
          inString = false;
          buffer.write(ch);
        } else if (ch == '\n') {
          buffer.write(r'\n');
        } else if (ch == '\r') {
          buffer.write(r'\r');
        } else if (ch == '\t') {
          buffer.write(r'\t');
        } else if (ch.codeUnitAt(0) < 0x20) {
          buffer.write(
            '\\u${ch.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
          );
        } else {
          buffer.write(ch);
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      }
      buffer.write(ch);
    }
    return buffer.toString();
  }

  /// Closes an unterminated string and any open `{`/`[` of truncated output
  /// (the model hit its token limit mid-object), then drops a dangling comma.
  static String _closeTruncatedObject(String text) {
    final stack = <String>[];
    var inString = false;
    var escaped = false;

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{' || ch == '[') {
        stack.add(ch);
      } else if (ch == '}' || ch == ']') {
        if (stack.isNotEmpty) stack.removeLast();
      }
    }

    // Nothing to close.
    if (!inString && stack.isEmpty) return text;

    final buffer = StringBuffer(text.trimRight());
    if (inString) buffer.write('"');
    while (stack.isNotEmpty) {
      final open = stack.removeLast();
      // A dangling comma before the closer would be invalid JSON.
      final soFar = buffer.toString().trimRight();
      if (soFar.endsWith(',')) {
        buffer.write(soFar.substring(0, soFar.length)); // keep text intact
      }
      buffer.write(open == '{' ? '}' : ']');
    }

    // Remove a trailing comma that now sits right before a closing bracket.
    return buffer.toString().replaceAll(RegExp(r',(\s*[}\]])'), r'$1');
  }

  /// Inserts the comma a model forgot between two properties:
  /// `{"a": 1 "b": 2}` -> `{"a": 1, "b": 2}`.
  /// Only ever applied as a last-resort candidate, never to valid input.
  static String _repairMissingCommas(String text) =>
      text.replaceAll(RegExp(r'("|\}|\])(\s+)(?=")'), r'$1,$2');

  /// Curly/typographic quotes -> straight quotes (both as delimiters and as
  /// content, where the straight form is at worst a cosmetic change).
  static String _normalizeSmartQuotes(String text) => text
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('‘', "'")
      .replaceAll('’', "'");

  /// `{'a': 1}` -> `{"a": 1}` for payloads written with single quotes only.
  static String _singleQuotesToDouble(String text) =>
      text.replaceAll(RegExp(r"'([^'\n]*)'"), r'"\1"');

  // -------------------------------------------------------------------
  // Friendly error text
  // -------------------------------------------------------------------

  /// Turns low-level exception text into something a user can act on.
  /// Anything unrecognised is passed through unchanged.
  static String friendlyError(Object error) {
    final text = error.toString();

    if (error is FormatException || text.contains('FormatException')) {
      return 'The AI returned an unexpected response. Please try again.';
    }
    if (text.contains('LocalGenerationException')) {
      return 'The local model could not produce a valid result. Please try again.';
    }
    if (text.startsWith('HiveError') || text.contains('unknown type')) {
      return 'Could not store this result on the device. Please try again.';
    }
    if (text.startsWith('GeminiException: ')) {
      return text.substring('GeminiException: '.length);
    }
    return text;
  }
}

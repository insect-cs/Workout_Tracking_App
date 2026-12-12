import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Why a network tool call failed. These codes are returned to the model as
/// structured errors; no free text is invented in place of missing data.
enum ToolNetworkFailure {
  offline,
  badScheme,
  unapprovedHost,
  redirectBlocked,
  timeout,
  requestFailed,
  httpError,
  rateLimited,
  tooLarge,
  badPayload,
  credentialUnavailable,
}

/// Safe exception: [detail] must never contain a credential, token, query
/// string or raw socket error with a key embedded in a URL.
class ToolNetworkException implements Exception {
  const ToolNetworkException(this.failure, this.detail);

  final ToolNetworkFailure failure;
  final String detail;

  String get code => failure.name;

  @override
  String toString() => 'ToolNetworkException($code): $detail';
}

/// An HTTPS endpoint the agent is explicitly allowed to call.
///
/// Credentials are referenced by name only. The model never supplies a secret;
/// [ToolHttpClient] resolves the name from [ToolCredentialStore] (secure
/// storage) and attaches it to the request.
class ApprovedEndpoint {
  const ApprovedEndpoint({
    required this.id,
    required this.host,
    this.pathPrefix = '/',
    this.allowedMethods = const {'GET'},
    this.credentialName,
    this.label = '',
  });

  final String id;
  final String host;
  final String pathPrefix;
  final Set<String> allowedMethods;
  final String? credentialName;
  final String label;

  bool matches(Uri uri, String method) {
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.toLowerCase() != host.toLowerCase()) return false;
    if (!uri.path.startsWith(pathPrefix)) return false;
    return allowedMethods.contains(method.toUpperCase());
  }
}

/// Allowlist of domains and credentialed endpoints used by internet tools.
class ToolNetworkPolicy {
  ToolNetworkPolicy({
    Set<String>? allowedHosts,
    List<ApprovedEndpoint>? endpoints,
  }) : allowedHosts = allowedHosts ?? defaultAllowedHosts,
       endpoints = endpoints ?? defaultEndpoints;

  /// Hosts that tools may retrieve from. Subdomains of an entry are allowed.
  final Set<String> allowedHosts;

  /// Credentialed REST endpoints. Only these may receive a stored credential.
  final List<ApprovedEndpoint> endpoints;

  static const Set<String> defaultAllowedHosts = {
    'duckduckgo.com',
    'bing.com',
    'wikipedia.org',
    'nih.gov',
    'openfoodfacts.org',
    'google.com',
    'github.com',
    // Preferred / trusted health & science sources (approved for retrieval;
    // trust tier is assessed separately by SourceVerifier).
    'usda.gov',
    'fdc.nal.usda.gov',
    'api.nal.usda.gov',
    'ncbi.nlm.nih.gov',
    'pubmed.ncbi.nlm.nih.gov',
    'cdc.gov',
    'fda.gov',
    'europa.eu',
    'who.int',
    'nhs.uk',
    'cochrane.org',
    'mayoclinic.org',
  };

  /// Built-in read-only endpoints. Adding a new integration means adding an
  /// entry here, not widening the generic allowlist.
  static const List<ApprovedEndpoint> defaultEndpoints = [
    ApprovedEndpoint(
      id: 'openfoodfacts',
      host: 'world.openfoodfacts.org',
      pathPrefix: '/cgi/',
      label: 'Open Food Facts',
    ),
    ApprovedEndpoint(
      id: 'wikipedia',
      host: 'en.wikipedia.org',
      pathPrefix: '/w/api.php',
      label: 'Wikipedia',
    ),
    ApprovedEndpoint(
      id: 'pubmed',
      host: 'eutils.ncbi.nlm.nih.gov',
      pathPrefix: '/entrez/eutils/',
      label: 'PubMed / NCBI',
    ),
  ];

  bool isHostAllowed(String host) {
    final lower = host.toLowerCase().trim();
    if (lower.isEmpty) return false;
    for (final allowed in allowedHosts) {
      if (lower == allowed || lower.endsWith('.$allowed')) return true;
    }
    return false;
  }

  ApprovedEndpoint? endpointFor(Uri uri, String method) {
    for (final endpoint in endpoints) {
      if (endpoint.matches(uri, method)) return endpoint;
    }
    return null;
  }
}

/// Connectivity detection with a bounded platform-channel call.
///
/// Injected into [ToolHttpClient] so offline/online behaviour is testable
/// without a real network.
class ToolConnectivity {
  ToolConnectivity({
    Connectivity? connectivity,
    this.timeout = const Duration(seconds: 3),
  }) : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  final Duration timeout;

  Future<bool> isOnline() async {
    try {
      final results = await _connectivity.checkConnectivity().timeout(timeout);
      if (results.isEmpty) return false;
      return !results.every((result) => result == ConnectivityResult.none);
    } catch (_) {
      // Unknown state is treated as offline so internet tools never pretend
      // they have verified something they could not reach.
      return false;
    }
  }

  /// Emits online/offline when connectivity changes. Used to recover when
  /// internet returns; internet tools re-check per call regardless.
  Stream<bool> get onConnectivityChanged => _connectivity
      .onConnectivityChanged
      .map((results) =>
          results.isNotEmpty &&
          !results.every((result) => result == ConnectivityResult.none))
      .handleError((_) => false);
}

/// Named credentials in Flutter Secure Storage.
///
/// Names are validated and values are never logged, returned to the model or
/// included in tool results. This keeps secrets out of prompts and history.
class ToolCredentialStore {
  ToolCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _prefix = 'workout_app.tool_credential.';

  final FlutterSecureStorage _storage;

  static final RegExp _validName = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,39}$');

  Future<void> write(String name, String value) async {
    final key = _checkedKey(name);
    await _storage.write(key: key, value: value.trim());
  }

  Future<String?> read(String name) async {
    try {
      return await _storage.read(key: _checkedKey(name));
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String name) async {
    await _storage.delete(key: _checkedKey(name));
  }

  /// Lookup function for [ToolHttpClient].
  Future<String?> Function(String name) lookup() => read;

  static String _checkedKey(String name) {
    if (!_validName.hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'Invalid credential name.');
    }
    return '$_prefix$name';
  }
}

/// Raw network response after allowlist, redirect, timeout and size checks.
class NetworkResponse {
  const NetworkResponse({
    required this.uri,
    required this.statusCode,
    required this.headers,
    required this.body,
    required this.fetchedAt,
  });

  final Uri uri;
  final int statusCode;
  final Map<String, String> headers;
  final String body;
  final DateTime fetchedAt;

  Object? decodeJson() => jsonDecode(body);

  Map<String, dynamic> decodeJsonObject() {
    final decoded = decodeJson();
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const ToolNetworkException(
      ToolNetworkFailure.badPayload,
      'Expected a JSON object.',
    );
  }
}

/// Central HTTP/HTTPS client for all internet tools.
///
/// Guarantees: HTTPS only, allowlisted hosts, validated redirects, bounded
/// timeouts, bounded retries for transient failures, capped response bodies,
/// and structured errors that never leak credentials.
class ToolHttpClient {
  ToolHttpClient({
    http.Client? client,
    ToolNetworkPolicy? policy,
    Future<bool> Function()? connectivityCheck,
    Duration? timeout,
    int maxRetries = 2,
    int maxRedirects = 3,
    int maxBytes = 512 * 1024,
    Duration Function(int attempt)? retryDelay,
    this.credentialLookup,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       policy = policy ?? ToolNetworkPolicy(),
       _isOnline = connectivityCheck ?? (() async => true),
       timeout = timeout ?? const Duration(seconds: 12),
       maxRetries = maxRetries < 0 ? 0 : maxRetries,
       maxRedirects = maxRedirects < 0 ? 0 : maxRedirects,
       maxBytes = maxBytes < 1024 ? 1024 : maxBytes,
       
       _retryDelay = retryDelay ??
           ((attempt) => Duration(milliseconds: 200 * attempt));

  final http.Client _client;
  final bool _ownsClient;
  final ToolNetworkPolicy policy;
  final Future<bool> Function() _isOnline;
  final Duration timeout;
  final int maxRetries;
  final int maxRedirects;
  final int maxBytes;
  final Future<String?> Function(String name)? credentialLookup;
  final Duration Function(int attempt) _retryDelay;

  /// Performs a validated request and returns the body as text.
  Future<NetworkResponse> fetchText(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
    String? credential,
    int? maxBytes,
  }) async {
    final upperMethod = method.toUpperCase();
    final approved = policy.endpointFor(uri, upperMethod);
    _validateTarget(uri, upperMethod, credential, approved);

    if (!await _isOnline()) {
      throw const ToolNetworkException(
        ToolNetworkFailure.offline,
        'No network connectivity.',
      );
    }

    String? secret;
    if (credential != null) {
      secret = await _resolveCredential(credential, approved);
    }

    ToolNetworkException? lastError;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        return await _fetchOnce(
          uri,
          method: upperMethod,
          headers: headers,
          body: body,
          secret: secret,
          maxBytes: maxBytes,
        );
      } on ToolNetworkException catch (error) {
        lastError = error;
        final retryable = upperMethod == 'GET' &&
            (error.failure == ToolNetworkFailure.timeout ||
                _isTransientHttpError(error));
        if (!retryable || attempt == maxRetries) rethrow;
        await Future.delayed(_retryDelay(attempt + 1));
      }
    }
    throw lastError ??
        const ToolNetworkException(
          ToolNetworkFailure.requestFailed,
          'Request failed.',
        );
  }

  /// Convenience for JSON APIs. Rejects non-JSON payloads with a structured
  /// error instead of handing HTML error pages to the model.
  Future<NetworkResponse> fetchJson(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
    String? credential,
    int? maxBytes,
  }) async {
    final response = await fetchText(
      uri,
      method: method,
      headers: {
        'Accept': 'application/json',
        ...?headers,
      },
      body: body,
      credential: credential,
      maxBytes: maxBytes,
    );
    try {
      response.decodeJson();
    } on FormatException {
      throw const ToolNetworkException(
        ToolNetworkFailure.badPayload,
        'Endpoint did not return valid JSON.',
      );
    }
    return response;
  }

  /// Connectivity check used by this client. Shared with the dispatcher so
  /// online/offline decisions are consistent across tools.
  Future<bool> isOnline() => _isOnline();

  void dispose() {
    if (_ownsClient) _client.close();
  }

  /// Sends one request, converting transport-level failures (socket errors,
  /// CORS "Failed to fetch" client errors, etc.) into structured
  /// [ToolNetworkException]s. Raw exceptions must never escape to tool code,
  /// where they would surface as "The internet tool has failed: clientException
  /// ..." instead of a clean structured error the fallback chain can use.
  Future<http.StreamedResponse> _sendWithTimeout(http.Request request) async {
    try {
      return await _client.send(request);
    } catch (error) {
      throw ToolNetworkException(
        ToolNetworkFailure.requestFailed,
        'Request failed: ${_clip(error.toString(), 160)}',
      );
    }
  }

  Future<NetworkResponse> _fetchOnce(
    Uri uri, {
    required String method,
    Map<String, String>? headers,
    Object? body,
    String? secret,
    int? maxBytes,
  }) async {
    var current = uri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final request = http.Request(method, current)
        ..followRedirects = false
        ..maxRedirects = 0;
      if (headers != null) request.headers.addAll(headers);
      if (secret != null) {
        request.headers['Authorization'] = 'Bearer $secret';
      }
      if (body != null) {
        request.body = jsonEncode(body);
        request.headers['Content-Type'] = 'application/json';
      }

      final streamed = await _sendWithTimeout(request).timeout(
        timeout,
        onTimeout: () => throw const ToolNetworkException(
          ToolNetworkFailure.timeout,
          'Request timed out.',
        ),
      );

      if (_isRedirect(streamed.statusCode)) {
        await streamed.stream.drain<Object?>(null);
        final location = streamed.headers['location'];
        if (location == null || location.isEmpty) {
          throw const ToolNetworkException(
            ToolNetworkFailure.redirectBlocked,
            'Redirect without a location.',
          );
        }
        final next = current.resolve(location);
        // A credential may only follow a redirect to the exact approved
        // endpoint. Otherwise it would be leaked to a redirected host.
        if (next.scheme.toLowerCase() != 'https' ||
            !policy.isHostAllowed(next.host) ||
            (secret != null && policy.endpointFor(next, method) == null)) {
          throw ToolNetworkException(
            ToolNetworkFailure.redirectBlocked,
            'Redirect to an unapproved location was blocked '
            '(${_safeHost(next)}).',
          );
        }
        current = next;
        continue;
      }

      if (streamed.statusCode >= 400) {
        await streamed.stream.drain<Object?>(null);
        final rateLimited = streamed.statusCode == 429;
        final retryable = rateLimited || streamed.statusCode >= 500;
        throw ToolNetworkException(
          rateLimited
              ? ToolNetworkFailure.rateLimited
              : retryable
                  ? ToolNetworkFailure.requestFailed
                  : ToolNetworkFailure.httpError,
          'Endpoint returned HTTP ${streamed.statusCode} '
          'for ${_safeHost(current)}.',
        );
      }

      final text = await _readLimited(streamed, maxBytes ?? this.maxBytes, secret);
      return NetworkResponse(
        uri: current,
        statusCode: streamed.statusCode,
        headers: Map<String, String>.from(streamed.headers),
        body: text,
        fetchedAt: DateTime.now().toUtc(),
      );
    }
    throw const ToolNetworkException(
      ToolNetworkFailure.redirectBlocked,
      'Too many redirects.',
    );
  }

  void _validateTarget(
    Uri uri,
    String method,
    String? credential,
    ApprovedEndpoint? approved,
  ) {
    if (uri.scheme.toLowerCase() != 'https') {
      throw const ToolNetworkException(
        ToolNetworkFailure.badScheme,
        'Only HTTPS requests are allowed.',
      );
    }
    if (credential != null) {
      if (approved == null) {
        throw ToolNetworkException(
          ToolNetworkFailure.unapprovedHost,
          'Credentialed access to ${_safeHost(uri)} is not approved.',
        );
      }
      if (approved.credentialName != credential) {
        throw const ToolNetworkException(
          ToolNetworkFailure.credentialUnavailable,
          'This endpoint does not accept that credential.',
        );
      }
      return;
    }
    if (!policy.isHostAllowed(uri.host)) {
      throw ToolNetworkException(
        ToolNetworkFailure.unapprovedHost,
        'Host ${_safeHost(uri)} is not on the allowlist.',
      );
    }
  }

  Future<String> _resolveCredential(
    String name,
    ApprovedEndpoint? approved,
  ) async {
    if (approved?.credentialName != name) {
      throw const ToolNetworkException(
        ToolNetworkFailure.credentialUnavailable,
        'This endpoint does not accept that credential.',
      );
    }
    final lookup = credentialLookup;
    if (lookup == null) {
      throw const ToolNetworkException(
        ToolNetworkFailure.credentialUnavailable,
        'No secure credential store is available.',
      );
    }
    final value = await lookup(name);
    if (value == null || value.trim().isEmpty) {
      throw const ToolNetworkException(
        ToolNetworkFailure.credentialUnavailable,
        'The requested credential is not configured.',
      );
    }
    return value.trim();
  }

  Future<String> _readLimited(
    http.StreamedResponse response,
    int maxBytes,
    String? secret,
  ) async {
    final completer = Completer<String>();
    final builder = BytesBuilder();
    StreamSubscription<List<int>>? subscription;
    subscription = response.stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxBytes) {
          subscription?.cancel();
          if (!completer.isCompleted) {
            completer.completeError(
              const ToolNetworkException(
                ToolNetworkFailure.tooLarge,
                'Response exceeded the size limit.',
              ),
            );
          }
          return;
        }
        builder.add(chunk);
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(
            utf8.decode(builder.takeBytes(), allowMalformed: true),
          );
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) {
          completer.completeError(
            ToolNetworkException(
              ToolNetworkFailure.requestFailed,
              _safeError(error, secret),
            ),
          );
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';

  static bool _isTransientHttpError(ToolNetworkException error) =>
      error.failure == ToolNetworkFailure.rateLimited ||
      error.detail.contains('HTTP 429') ||
      error.detail.contains('HTTP 5');

  /// Host + path only. Queries and fragments are dropped because they may
  /// contain keys supplied by a user or embedded in a provider URL.
  static String _safeHost(Uri uri) {
    final path = uri.path.isEmpty ? '' : uri.path;
    return '${uri.scheme}://${uri.host}$path';
  }

  static String _safeError(Object error, String? secret) {
    var text = error.toString();
    if (secret != null && secret.isNotEmpty) {
      text = text.replaceAll(secret, '[redacted]');
    }
    if (text.length > 160) text = '${text.substring(0, 159)}…';
    return text;
  }
}

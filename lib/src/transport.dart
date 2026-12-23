import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart' show GbkCodec;

import 'models.dart';

/// Raw response before engine-specific parsing. Useful for fixture replay.
final class SearchPage {
  /// Creates a response for a live request or a test fixture.
  const SearchPage(this.status, this.body, {this.location, this.retryAfter});

  /// HTTP status code.
  final int status;

  /// Decoded HTML or JSON from the engine.
  final String body;

  /// Redirect location, if supplied by the engine.
  final String? location;

  /// Suggested delay before retrying a blocked engine.
  final Duration? retryAfter;
}

/// Loads an engine's [endpoint] for the requested [language] (`zh` or `en`).
///
/// Stop outstanding work when [abort] completes, including on timeout or
/// cancellation. Tests can return a fixed [SearchPage] without network I/O.
typedef SearchTransport = Future<SearchPage> Function(
  Uri endpoint,
  String language,
  Future<void> abort,
);

Future<SearchPage> fetchPage(
  Uri endpoint,
  String language,
  Future<void> abort, {
  void Function(int bytes)? onBodyBytes,
}) async {
  const maxBytes = 2 * 1024 * 1024;
  final client = HttpClient()
    ..autoUncompress = false
    ..userAgent = 'AgentOS-WebSearch/0.1';
  unawaited(abort.then((_) => client.close(force: true)));
  try {
    final request = await client.getUrl(endpoint);
    // Never forward a query to a location selected by a redirect.
    request.followRedirects = false;
    request.headers.set(
      'Accept-Language',
      language == 'zh' ? 'zh-CN,zh;q=0.9,en;q=0.6' : 'en-US,en;q=0.9',
    );
    request.headers.set(
      'Accept',
      'text/html,application/xhtml+xml,application/json;q=0.8',
    );
    final response = await request.close();
    if (response.statusCode != 200) {
      final retry = response.headers.value('retry-after');
      return SearchPage(
        response.statusCode,
        '',
        location: response.headers.value('location'),
        retryAfter: retry == null ? null : _delay(retry),
      );
    }
    // Count the payload before decompression, including partial reads.
    var downloaded = 0;
    final payload = response.map((chunk) {
      onBodyBytes?.call(chunk.length);
      downloaded += chunk.length;
      if (downloaded > maxBytes) throw SearchStatus.tooLarge;
      return chunk;
    });
    final gzipEncoded =
        response.headers
            .value(HttpHeaders.contentEncodingHeader)
            ?.toLowerCase() ==
        'gzip';
    final body = gzipEncoded ? payload.transform(gzip.decoder) : payload;
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in body) {
      if (buffer.length + chunk.length > maxBytes) throw SearchStatus.tooLarge;
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    final charset = response.headers.contentType?.charset?.toLowerCase();
    final text = switch (charset) {
      'gb2312' ||
      'gbk' ||
      'gb18030' => const GbkCodec(allowMalformed: true).decode(bytes),
      'iso-8859-1' => latin1.decode(bytes),
      _ => utf8.decode(bytes, allowMalformed: true),
    };
    return SearchPage(response.statusCode, text);
  } finally {
    client.close(force: true);
  }
}

Duration? _delay(String value) {
  final seconds = int.tryParse(value);
  if (seconds != null) return Duration(seconds: seconds.clamp(0, 86400));
  try {
    return HttpDate.parse(value).difference(DateTime.now());
  } on FormatException {
    return null;
  }
}

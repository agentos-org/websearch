import 'dart:collection';
import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'models.dart';
import 'transport.dart';

Uri endpoint(
  SearchEngine engine,
  String query,
  String language,
) => switch (engine) {
  SearchEngine.bing => Uri.https('www.bing.com', '/search', {'q': query}),
  SearchEngine.baidu => Uri.https('www.baidu.com', '/s', {
    'wd': query,
    'tn': 'json',
    'rn': '10',
    'pn': '0',
  }),
  SearchEngine.google => Uri.https('www.google.com', '/search', {
    'q': query,
    'hl': language == 'zh' ? 'zh-CN' : 'en',
  }),
  SearchEngine.duckduckgo => Uri.https('html.duckduckgo.com', '/html/', {
    'q': query,
  }),
  SearchEngine.brave => Uri.https('search.brave.com', '/search', {'q': query}),
  SearchEngine.sogou => Uri.https('www.sogou.com', '/web', {
    'query': query,
    'ie': 'utf8',
  }),
  SearchEngine.so360 => Uri.https('www.so.com', '/s', {'q': query}),
  SearchEngine.yandex => Uri.https('yandex.com', '/search/', {'text': query}),
  SearchEngine.yahoo => Uri.https('search.yahoo.com', '/search', {'p': query}),
  SearchEngine.mojeek => Uri.https('www.mojeek.com', '/search', {'q': query}),
  SearchEngine.qwant => Uri.https('www.qwant.com', '/', {
    'q': query,
    't': 'web',
  }),
  SearchEngine.ecosia => Uri.https('www.ecosia.org', '/search', {'q': query}),
  SearchEngine.startpage => Uri.https('www.startpage.com', '/sp/search', {
    'query': query,
  }),
};

typedef ParsedPage = ({SearchStatus status, List<SearchResult> results});
ParsedPage _empty(SearchStatus status) => (status: status, results: const []);

final _challenge = RegExp(
  r'captcha|antispider|/sorry/|wappass\.baidu|/ds_svcp|/challenge|anomaly-modal|verify you are human|百度安全验证|搜狗搜索访问异常',
  caseSensitive: false,
);
final _noResults = RegExp(
  r'no results (found|for)|did not match any documents|there are no results|没有与此相关的结果|没有找到.*?相关|找不到和您查询',
  caseSensitive: false,
);

ParsedPage parsePage(SearchEngine engine, SearchPage page) {
  if (page.status == 429) return _empty(SearchStatus.rateLimited);
  if (page.status == 403) return _empty(SearchStatus.accessDenied);
  if (page.status == 202 ||
      (engine == SearchEngine.yahoo &&
          (page.location ?? '').contains('/_bv/')) ||
      _challenge.hasMatch(page.location ?? '')) {
    return _empty(SearchStatus.verificationRequired);
  }
  if (page.status >= 300 && page.status < 400) {
    return _empty(SearchStatus.redirect);
  }
  if (page.status != 200) return _empty(SearchStatus.httpError);
  final body = page.body;
  if (engine == SearchEngine.baidu && body.trimLeft().startsWith('{')) {
    return _baiduFeed(body);
  }
  final doc = html.parse(body);
  if (doc.querySelector('#anubis_challenge') != null) {
    return _empty(SearchStatus.verificationRequired);
  }
  final results = <SearchResult>[];
  final seen = <String>{};
  for (final hit in _extract(doc, engine)) {
    final result = _result(engine, hit);
    if (result != null && seen.add(canonical(result.url))) results.add(result);
    if (results.length == 12) break;
  }
  if (results.isNotEmpty) return (status: SearchStatus.ok, results: results);
  if (_challenge.hasMatch(doc.querySelector('title')?.text ?? '') ||
      doc.querySelector(
            '#b_captcha, #captcha, .anomaly-modal, form[action*="captcha"], #challenge-form, .g-recaptcha',
          ) !=
          null) {
    return _empty(SearchStatus.verificationRequired);
  }
  if (engine == SearchEngine.qwant &&
      (doc.body?.text.contains('not yet available in your country') ?? false)) {
    return _empty(SearchStatus.regionUnavailable);
  }
  if (body.contains('/retry/enablejs') ||
      body.contains('enable JavaScript to continue')) {
    return _empty(SearchStatus.javascriptRequired);
  }
  if (body.contains('location.href.replace("https://", "http://")')) {
    return _empty(SearchStatus.redirect);
  }
  if (doc.querySelector(
            '.b_no, .no-results, #no-results, .result--no-result',
          ) !=
          null ||
      _noResults.hasMatch(doc.body?.text ?? '')) {
    return _empty(SearchStatus.noResults);
  }
  return _empty(SearchStatus.invalidPage);
}

typedef _Hit = ({String title, String? url, String snippet});

Iterable<Element> _ancestors(Element child) sync* {
  for (var parent = child.parent; parent != null; parent = parent.parent) {
    yield parent;
  }
}

Iterable<_Hit> _extract(Document doc, SearchEngine engine) sync* {
  if (engine == SearchEngine.startpage) {
    yield* _startpageData(doc);
  }
  if (engine == SearchEngine.google) {
    for (final heading in doc.querySelectorAll('a[href] h3')) {
      final parents = _ancestors(heading);
      final link = parents.firstWhere((p) => p.localName == 'a');
      final card =
          parents
              .where(
                (p) => p.classes.any(
                  const {'g', 'MjjYud', 'Gx5Zad', 'tF2Cxc'}.contains,
                ),
              )
              .firstOrNull ??
          link.parent;
      if (parents.any(
        (p) =>
            p.id == 'tads' ||
            p.id == 'bottomads' ||
            p.attributes.containsKey('data-text-ad'),
      )) {
        continue;
      }
      yield (
        title: heading.text,
        url: link.attributes['href'],
        snippet:
            card
                ?.querySelector(
                  '.VwiC3b, .IsZvec, .st, .s3v9rd, .BNeawe.s3v9rd',
                )
                ?.text ??
            '',
      );
    }
    return;
  }
  // Each selector is scoped to one organic result. No generic page-wide
  // fallback that would turn navigation or a verification prompt into hits.
  final (cardSelector, linkSelector, snippetSelector) = switch (engine) {
    SearchEngine.bing => (
      'li.b_algo',
      'h2 a[href]',
      '.b_caption p, .b_lineclamp2, p',
    ),
    SearchEngine.baidu => (
      '#content_left .result, #content_left .result-op, .c-container',
      'h3 a[href]',
      '.c-abstract, [class*="content-right"], [class*="summary"]',
    ),
    SearchEngine.duckduckgo => (
      '.result:not(.result--ad)',
      'a.result__a',
      '.result__snippet',
    ),
    SearchEngine.brave => (
      '.snippet, div[data-type="web"]',
      'a[href]',
      '.content, .description, .snippet-description',
    ),
    SearchEngine.sogou => (
      '.vrwrap, .rb',
      'h3.vr-title a[href], h3.pt a[href]',
      '[class*="__summary"], .ft, .attribute-centent, .space-txt, .str_info',
    ),
    SearchEngine.so360 => (
      'li.res-list',
      'h3.res-title a[href]',
      '[data-result-summary], .res-desc, .res-list-summary',
    ),
    SearchEngine.yandex => (
      'li.serp-item, .Organic',
      'a.OrganicTitle-Link, a.b-serp-item__title-link, h2 a[href], h3 a[href]',
      '.OrganicTextContentSpan, .OrganicTextContent, .b-serp-item__text, .TextContainer',
    ),
    SearchEngine.yahoo => (
      '.algo-sr, .algo',
      '.compTitle a[href], h3 a[href]',
      '.compText, .compAbstract, .lh-16',
    ),
    SearchEngine.mojeek => (
      'ul.results-standard li',
      'h2 a[href], a.ob',
      'p.s',
    ),
    SearchEngine.qwant => (
      'section article, article[data-testid="webResult"]',
      'h2 a[href], h3 a[href]',
      'p',
    ),
    SearchEngine.ecosia => (
      '.result, [data-test-id="organic-result"]',
      'a.result-title, a.result-title__link, h2 a[href], a[data-test-id="result-link"]',
      '.result-snippet, .result__description, p',
    ),
    SearchEngine.startpage => (
      '.w-gl__result, .result',
      'a.w-gl__result-url, a.w-gl__result-title, a.result-link, h3 a[href]',
      '.w-gl__description, .description, p',
    ),
    SearchEngine.google => throw StateError('handled above'),
  };
  for (final card in doc.querySelectorAll(cardSelector)) {
    if ((engine == SearchEngine.startpage &&
            _ancestors(card).any((e) => e.id == 'sponsored')) ||
        card.classes.any(
          const {'b_ad', 'ad', 'ec-tuiguang', 'result--ad'}.contains,
        ) ||
        card.attributes['data-type'] == 'ad' ||
        card.attributes.containsKey('data-text-ad') ||
        card.querySelector(
              '.badge--ad, .ad-label, .result__badge--ad, .ec-tuiguang',
            ) !=
            null) {
      continue;
    }
    final link = card.querySelector(linkSelector);
    if (link == null) continue;
    final href = link.attributes['href'];
    final url = switch (engine) {
      SearchEngine.baidu =>
        card.attributes['mu'] ?? link.attributes['data-landurl'] ?? href,
      SearchEngine.sogou =>
        link.attributes['data-url'] ??
            card.querySelector('[data-url]')?.attributes['data-url'] ??
            href,
      SearchEngine.so360 =>
        link.attributes['data-mdurl'] ?? link.attributes['data-cache'] ?? href,
      _ => href,
    };
    final heading = switch (engine) {
      SearchEngine.brave => card.querySelector(
        '.title, .snippet-title, h2, h3',
      ),
      SearchEngine.yahoo || SearchEngine.mojeek || SearchEngine.startpage =>
        card.querySelector('.w-gl__result-title, h3, h2'),
      _ => null,
    };
    yield (
      title: heading?.text ?? link.text,
      url: url,
      snippet: card.querySelector(snippetSelector)?.text ?? '',
    );
  }
}

// Some Startpage responses include the organic cards only as JSON in the
// initial HTML. Read the data object without executing any script.
Iterable<_Hit> _startpageData(Document doc) sync* {
  final marker = RegExp(r'UIStartpage\.AppSerpWeb,\s*(?=\{)');
  for (final script in doc.querySelectorAll('script')) {
    final text = script.text;
    final start = marker.firstMatch(text)?.end;
    if (start == null) continue;
    final end = text.indexOf('}})', start);
    if (end < 0) continue;
    Object? section;
    try {
      section = jsonDecode(text.substring(start, end + 2));
    } on FormatException {
      continue;
    }
    for (final key in ['render', 'presenter', 'regions', 'mainline']) {
      section = section is Map ? section[key] : null;
    }
    if (section is! List) continue;
    for (final group in section.whereType<Map>()) {
      final cards = group['results'];
      if (group['display_type'] != 'web-google' || cards is! List) continue;
      for (final card in cards.whereType<Map>()) {
        final title = card['title'];
        final url = card['clickUrl'];
        if (title is! String || url is! String) continue;
        yield (
          title: html.parseFragment(title).text ?? '',
          url: url,
          snippet:
              html.parseFragment(card['description']?.toString() ?? '').text ??
              '',
        );
      }
    }
  }
}

ParsedPage _baiduFeed(String body) {
  final decoded = jsonDecode(body);
  final entries = decoded is Map && decoded['feed'] is Map
      ? decoded['feed']['entry']
      : null;
  if (entries is! List) return _empty(SearchStatus.invalidPage);
  if (entries.isEmpty) return _empty(SearchStatus.noResults);
  final results = <SearchResult>[];
  for (final item in entries.whereType<Map>()) {
    if (item['title'] is! String ||
        item['url'] is! String ||
        item['isAd'] == true) {
      continue;
    }
    final result = _result(SearchEngine.baidu, (
      title: html.parseFragment(item['title'] as String).text ?? '',
      url: item['url'] as String,
      snippet: html.parseFragment(item['abs']?.toString() ?? '').text ?? '',
    ));
    if (result != null) results.add(result);
    if (results.length == 12) break;
  }
  return (
    status: results.isEmpty ? SearchStatus.invalidPage : SearchStatus.ok,
    results: results,
  );
}

String _clean(String text, int limit) => String.fromCharCodes(
  text
      .replaceAll(RegExp(r'[\s\u0000-\u001f\u200b-\u200f]+'), ' ')
      .trim()
      .runes
      .take(limit),
);

SearchResult? _result(SearchEngine engine, _Hit hit) {
  final title = _clean(hit.title, 180);
  if (title.isEmpty || hit.url == null) return null;
  final url = _target(engine, hit.url!.trim());
  if (url == null) return null;
  return SearchResult(
    title: title,
    url: url,
    content: _clean(hit.snippet, 240),
    engine: engine,
  );
}

Uri? _target(SearchEngine engine, String raw) {
  if (raw.isEmpty || raw.length > 4096) return null;
  try {
    var uri = Uri.parse(raw.startsWith('//') ? 'https:$raw' : raw);
    if (engine == SearchEngine.duckduckgo && uri.path == '/l/') {
      uri = Uri.parse(uri.queryParameters['uddg'] ?? '');
    } else if (engine == SearchEngine.google && uri.path == '/url') {
      uri = Uri.parse(
        uri.queryParameters['q'] ?? uri.queryParameters['url'] ?? '',
      );
    } else if (engine == SearchEngine.yahoo &&
        (uri.host == 'r.search.yahoo.com' ||
            uri.host.endsWith('.r.search.yahoo.com'))) {
      final target = uri.pathSegments
          .where((s) => s.startsWith('RU='))
          .firstOrNull;
      if (target == null) return null;
      uri = Uri.parse(target.substring(3));
    } else if (engine == SearchEngine.bing && uri.path == '/ck/a') {
      final target = uri.queryParameters['u'] ?? '';
      if (!target.startsWith('a1')) return null;
      uri = Uri.parse(
        utf8.decode(base64Url.decode(base64Url.normalize(target.substring(2)))),
      );
    }
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        !uri.host.contains('.') ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.localhost') ||
        RegExp(r'^[\d.]+$').hasMatch(uri.host) ||
        uri.host.contains(':')) {
      return null;
    }
    if ((uri.host.endsWith('.bing.com') && uri.path.startsWith('/aclick')) ||
        uri.host == 'ai.so.com' ||
        (uri.host.endsWith('.so.com') && uri.path == '/link') ||
        (uri.host.endsWith('.sogou.com') && uri.path == '/link') ||
        (uri.host.endsWith('.baidu.com') && uri.path == '/link') ||
        (uri.host.endsWith('.google.com') && uri.path == '/aclk')) {
      return null;
    }
    return uri;
  } on FormatException {
    return null;
  }
}

/// Only normalize for comparison. Keep the original query and fragment for use.
String canonical(Uri url) {
  final params = SplayTreeMap<String, List<String>>.of(url.queryParametersAll)
    ..removeWhere(
      (k, _) =>
          k.toLowerCase().startsWith('utm_') ||
          const {
            'gclid',
            'fbclid',
            'msclkid',
            'yclid',
          }.contains(k.toLowerCase()),
    );
  final path = url.path.replaceFirst(RegExp(r'/$'), '');
  return url
      .replace(path: path, queryParameters: params, fragment: '')
      .toString();
}

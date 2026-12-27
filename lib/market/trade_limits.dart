import 'dart:io';
import 'dart:math' as math;

/// Trade shares policies between endpoints and locales. Learn their names
/// from the responses rather than assuming fixed quotas for search and fetch.
class TradeLimits {
  final _policies = <String, String>{};
  final _until = <String, DateTime>{};

  String _route(Uri url) => url.pathSegments.elementAtOrNull(2) ?? '';

  DateTime? pauseUntil(Uri url) {
    final route = _route(url);
    DateTime? deadline(String name) => _until[_policies[name] ?? name];
    final own = deadline(route);
    // A new search is wasted if we can't fetch even the first ten listings.
    final fetch = route == 'search' ? deadline('fetch') : null;
    if (fetch != null && (own == null || fetch.isAfter(own))) return fetch;
    return own;
  }

  void observe(Uri url, HttpHeaders headers, DateTime now) {
    final route = _route(url);
    final policy = headers['x-rate-limit-policy']?.firstOrNull?.trim();
    if (policy != null && policy.isNotEmpty) _policies[route] = policy;
    final key = _policies[route] ?? route;
    var seconds = 0;
    headers.forEach((name, values) {
      if (!name.startsWith('x-rate-limit-') || !name.endsWith('-state')) return;
      final limits = headers[name.substring(0, name.length - '-state'.length)];
      if (limits == null) return;
      // Rule = maximum:period:penalty. State = hits:period:active restriction.
      // The penalty isn't an instruction to sleep on a successful response.
      final maxima = {
        for (final (max, period, _) in _windows(limits)) period: max,
      };
      for (final (hits, period, active) in _windows(values)) {
        seconds = math.max(seconds, active);
        final max = maxima[period];
        if (max == null || max == 0 || hits == 0 || hits < max - 1) continue;
        // Keep one spare request. If another client already used it, wait
        // out the whole window before sending anything else.
        seconds = math.max(seconds, hits >= max ? math.max(period, 60) : 60);
      }
    });
    if (seconds == 0) return;
    final until = now.add(Duration(seconds: seconds));
    if (_until[key]?.isAfter(until) != true) _until[key] = until;
  }

  static Iterable<(int, int, int)> _windows(List<String> values) sync* {
    for (final part in values.expand((v) => v.split(','))) {
      final fields = part
          .split(':')
          .map((s) => int.tryParse(s.trim()))
          .toList();
      if (fields case [final int count, final int period, final int penalty]
          when count >= 0 &&
              period > 0 &&
              period <= 86400 &&
              penalty >= 0 &&
              penalty <= 86400) {
        yield (count, period, penalty);
      }
    }
  }
}

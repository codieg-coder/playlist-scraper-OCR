/// A port of Python's `difflib.SequenceMatcher(None, a, b).ratio()`.
///
/// The desktop app's thresholds (0.8 for "same OCR line", 0.85 for "same song", ...) were
/// tuned against this exact measure, so it is ported as-is rather than swapped for another
/// fuzzy-match score. Python's "autojunk" heuristic only kicks in for strings of 200+
/// characters, which song titles never are, so it is left out.
library;

double ratio(String a, String b) {
  final total = a.length + b.length;
  if (total == 0) return 1.0;
  return 2.0 * _matches(a, b) / total;
}

int _matches(String a, String b) {
  // b2j: character -> ascending positions in b
  final b2j = <int, List<int>>{};
  for (var j = 0; j < b.length; j++) {
    b2j.putIfAbsent(b.codeUnitAt(j), () => <int>[]).add(j);
  }
  var matched = 0;
  final queue = <List<int>>[
    [0, a.length, 0, b.length]
  ];
  while (queue.isNotEmpty) {
    final q = queue.removeLast();
    final alo = q[0], ahi = q[1], blo = q[2], bhi = q[3];
    final m = _longest(a, b2j, alo, ahi, blo, bhi);
    final i = m[0], j = m[1], k = m[2];
    if (k > 0) {
      matched += k;
      if (alo < i && blo < j) queue.add([alo, i, blo, j]);
      if (i + k < ahi && j + k < bhi) queue.add([i + k, ahi, j + k, bhi]);
    }
  }
  return matched;
}

/// Longest common block in a[alo:ahi] and b[blo:bhi]; earliest in a, then in b, on ties.
List<int> _longest(String a, Map<int, List<int>> b2j, int alo, int ahi, int blo, int bhi) {
  var besti = alo, bestj = blo, bestsize = 0;
  var j2len = <int, int>{};
  for (var i = alo; i < ahi; i++) {
    final newj2len = <int, int>{};
    for (final j in b2j[a.codeUnitAt(i)] ?? const <int>[]) {
      if (j < blo) continue;
      if (j >= bhi) break;
      final k = (j2len[j - 1] ?? 0) + 1;
      newj2len[j] = k;
      if (k > bestsize) {
        besti = i - k + 1;
        bestj = j - k + 1;
        bestsize = k;
      }
    }
    j2len = newj2len;
  }
  return [besti, bestj, bestsize];
}

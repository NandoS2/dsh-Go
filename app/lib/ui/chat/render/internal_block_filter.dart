/// Drops agent-internal blocks from a reply before it is rendered.
///
/// Some agents write their working notes and tool calls as plain text: a
/// `<freepi_plan>` outline, then the raw `<bash>`/`<parameter>`/`<invoke>`
/// markup of a tool call. None of it is part of the answer, and rendered it
/// only makes the transcript noisy, so whole wrapper elements are removed here
/// before any Markdown parsing.
///
/// Fenced code blocks are left untouched: a reply may be documenting that very
/// markup, and stripping it there would corrupt the example it teaches. For the
/// same reason an unfinished block stops at the next fence instead of eating it.
///
/// Only complete wrappers go: the text around them is kept. An opener with no
/// closing tag — a block still arriving — hides everything from there to the
/// next fence (or the end), which is what an unfinished block should look like.
library;

/// Wrapper elements that never belong in a rendered reply.
const _blockTags = <String>[
  'freepi_plan',
  'bash',
  'invoke',
  'tool_call',
  'antml:invoke',
  'antml:parameter',
  'parameter',
];

final _openers = <String, RegExp>{
  for (final tag in _blockTags) tag: RegExp('<$tag\\b[^>]*>', caseSensitive: false),
};

final _closers = <String, RegExp>{
  for (final tag in _blockTags) tag: RegExp('</$tag\\s*>', caseSensitive: false),
};

/// Zero-width characters a model puts before a tag to keep it literal.
final _zeroWidth = RegExp('[\u200B\u200C\u200D\uFEFF]');

final _blankRuns = RegExp(r'\n[ \t]*(\n[ \t]*){2,}');

/// A fence line: three or more backticks or tildes, the rest is an info string.
final _fenceLine = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');

/// [text] with every [_blockTags] element removed, outside code fences.
String stripInternalBlocks(String text) {
  if (!text.contains('<')) return text;
  final src = text.replaceAll(_zeroWidth, '');
  final fences = _fenceRanges(src);
  final out = StringBuffer();
  var i = 0;
  while (i < src.length) {
    final fence = _fenceStartingAt(fences, i);
    if (fence != null) {
      out.write(src.substring(fence.$1, fence.$2));
      i = fence.$2;
      continue;
    }
    final at = src.indexOf('<', i);
    if (at < 0) {
      out.write(src.substring(i));
      break;
    }
    // A `<` inside a code fence is literal text, not an opener: copy the whole
    // fence at once and move past it.
    final fence = _fenceAround(fences, at);
    if (fence != null) {
      out.write(src.substring(i, fence.$2));
      i = fence.$2;
      continue;
    }
    final tag = _openerAt(src, at);
    if (tag == null) {
      out.write(src.substring(i, at + 1));
      i = at + 1;
      continue;
    }
    out.write(src.substring(i, at));
    final close = _closers[tag]!.firstMatch(src.substring(at));
    if (close != null) {
      // A complete block: drop it and keep what follows.
      i = at + close.end;
    } else {
      // Unfinished: drop up to the next fence, which stays literal.
      final next = _fenceAfter(fences, at);
      i = next ?? src.length;
    }
    out.write('\n');
  }
  final cleaned = out.toString().replaceAll(_blankRuns, '\n\n');
  return cleaned.trim();
}

/// Fenced code block [start, end) ranges, fence lines included.
List<(int, int)> _fenceRanges(String src) {
  final ranges = <(int, int)>[];
  String? open;
  var start = 0;
  var i = 0;
  while (i <= src.length) {
    final nl = src.indexOf('\n', i);
    final end = nl < 0 ? src.length : nl;
    final m = _fenceLine.firstMatch(src.substring(i, end));
    if (m != null) {
      final marker = m.group(1)!;
      if (open == null) {
        open = marker;
        start = i;
      } else if (marker[0] == open[0] && marker.length >= open.length) {
        ranges.add((start, end));
        open = null;
      }
    }
    if (nl < 0) break;
    i = nl + 1;
  }
  // An unclosed fence runs to the end: everything after it is code.
  if (open != null) ranges.add((start, src.length));
  return ranges;
}

(int, int)? _fenceStartingAt(List<(int, int)> fences, int i) {
  for (final f in fences) {
    if (f.$1 == i) return f;
  }
  return null;
}

/// The fence range containing [at], or null.
(int, int)? _fenceAround(List<(int, int)> fences, int at) {
  for (final f in fences) {
    if (at >= f.$1 && at < f.$2) return f;
  }
  return null;
}

int? _fenceAfter(List<(int, int)> fences, int at) {
  for (final f in fences) {
    if (f.$1 > at) return f.$1;
  }
  return null;
}

/// The tag whose opener starts at [index], or null.
String? _openerAt(String src, int index) {
  for (final entry in _openers.entries) {
    if (entry.value.matchAsPrefix(src, index) != null) return entry.key;
  }
  return null;
}

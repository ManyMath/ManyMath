/// A small LaTeX *document* model on top of ratex's *math*
/// engine.
///
/// RaTeX renders formulas; a full document page also has prose around
/// them. This parser understands just enough document LaTeX for that:
/// comments, `\begin{document}` bodies, `\maketitle` metadata, sections,
/// paragraphs with inline math and `\textbf`/`\textit`/`\emph`, single-level
/// `itemize`/`enumerate` lists, and display math (`$$...$$`, `\[...\]`, and
/// the math environments RaTeX lays out natively, like `align`). Everything
/// else passes through as plain text; the parser never throws.
///
/// Math constructs additionally carry their code-unit span in the *original*
/// source string (delimiters included), tracked through line-ending
/// normalization and comment stripping, so tooling like the error panel can
/// jump from a failed formula back to the exact editor selection.
library;

import 'compat_macros.g.dart';
import 'tikz_model.dart';

export 'tikz_model.dart' show TikzDiagram;

/// One block of a parsed document, in source order.
sealed class DocBlock {
  const DocBlock();
}

final class TitleBlock extends DocBlock {
  const TitleBlock({
    this.title,
    this.author,
    this.date,
    this.titleSourceMap,
    this.authorSourceMap,
    this.dateSourceMap,
    this.titleSpans,
    this.authorSpans,
    this.dateSpans,
  });

  final String? title;
  final String? author;
  final String? date;
  final List<int>? titleSourceMap;
  final List<int>? authorSourceMap;
  final List<int>? dateSourceMap;

  /// The metadata as parsed with the document's own macros, labels and
  /// citations, like the body. Null for a block built without a document.
  final List<DocInline>? titleSpans;
  final List<DocInline>? authorSpans;
  final List<DocInline>? dateSpans;

  /// What to render for each field: the document-aware spans, or a plain
  /// parse of the source for a block built by hand. A field set to nothing,
  /// like `\date{}`, is absent, as in LaTeX, where it leaves no line.
  List<DocInline>? get titleInlines =>
      _present(titleSpans ?? _plainMetadata(title, titleSourceMap));
  List<DocInline>? get authorInlines =>
      _present(authorSpans ?? _plainMetadata(author, authorSourceMap));
  List<DocInline>? get dateInlines =>
      _present(dateSpans ?? _plainMetadata(date, dateSourceMap));

  /// The fields that are present, in display order.
  List<List<DocInline>> get metadataInlines => <List<DocInline>>[
    ?titleInlines,
    ?authorInlines,
    ?dateInlines,
  ];
}

/// Whether the next text follows a forced line break.
bool _atLineStart(List<DocInline> spans) => switch (spans.lastOrNull) {
  TextRun(text: '\n') => true,
  _ => false,
};

List<DocInline>? _present(List<DocInline>? spans) =>
    spans == null ||
        spans.every((span) => span is TextRun && span.text.trim().isEmpty)
    ? null
    : spans;

List<DocInline>? _plainMetadata(String? source, List<int>? sourceMap) =>
    source == null ? null : parseInline(source, sourceMap: sourceMap);

final class HeadingBlock extends DocBlock {
  const HeadingBlock(this.level, this.spans, {this.sourceStart});

  /// 1 = `\section`, 2 = `\subsection`, 3 = `\subsubsection`.
  final int level;
  final List<DocInline> spans;

  /// Where the heading command starts in the original document source, when
  /// the heading comes from one.
  final int? sourceStart;
}

/// A heading in a document's outline.
final class OutlineEntry {
  const OutlineEntry({
    required this.level,
    required this.title,
    required this.blockIndex,
    this.sourceStart,
  });

  final int level;
  final String title;

  /// The heading's index in the top-level block list.
  final int blockIndex;
  final int? sourceStart;
}

/// The document's top-level headings, in order, with their text flattened.
List<OutlineEntry> documentOutline(List<DocBlock> blocks) {
  final entries = <OutlineEntry>[];
  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    if (block is! HeadingBlock) continue;
    final title = block.spans
        .map(
          (span) => switch (span) {
            TextRun(:final text) => text,
            InlineMath(:final latex) => latex,
          },
        )
        .join()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (title.isEmpty) continue;
    entries.add(
      OutlineEntry(
        level: block.level,
        title: title,
        blockIndex: i,
        sourceStart: block.sourceStart,
      ),
    );
  }
  return entries;
}

final class ParagraphBlock extends DocBlock {
  const ParagraphBlock(this.spans);

  final List<DocInline> spans;
}

final class DisplayMathBlock extends DocBlock {
  const DisplayMathBlock(
    this.latex, {
    this.sourceStart,
    this.sourceEnd,
    this.latexSourceMap,
  });

  /// The formula source handed to RaTeX (for environments, includes the
  /// surrounding `\begin{...}...\end{...}`).
  final String latex;

  /// Code-unit span of the whole construct (delimiters included) in the
  /// original document source, when known.
  final int? sourceStart;
  final int? sourceEnd;

  /// `latexSourceMap[i]` is the original-source index of `latex[i]`, when
  /// known: the exact mapping for engine-reported error offsets (stripped
  /// comments and normalized line endings make a plain substring search
  /// unreliable).
  final List<int>? latexSourceMap;
}

/// `bullet` for `itemize`, `numbered` for `enumerate`, `description` for
/// `description` (each item's `\item[label]` is required and shown bolded
/// ahead of the item, rather than a bullet or number).
enum ListStyle { bullet, numbered, description }

final class ListBlock extends DocBlock {
  const ListBlock({required this.style, required this.items});

  final ListStyle style;

  /// Each item is a full block sequence: real papers nest lists, display
  /// math, and even theorem environments inside a single `\item`.
  final List<List<DocBlock>> items;
}

/// A verbatim-like environment (`lstlisting`, `verbatim`, `Verbatim`,
/// `minted`): shown as preformatted monospace text, with no macro or math
/// interpretation of its contents.
final class CodeBlock extends DocBlock {
  const CodeBlock(this.code);

  final String code;
}

/// One `\bibitem{key}` entry of a `\begin{thebibliography}` block, numbered
/// in declaration order (see [_collectReferences]).
final class BibliographyEntry {
  const BibliographyEntry({required this.number, required this.spans});

  final int number;
  final List<DocInline> spans;
}

final class BibliographyBlock extends DocBlock {
  const BibliographyBlock(this.entries);

  final List<BibliographyEntry> entries;
}

/// A `quote`/`quotation` environment: shown indented, set off from the
/// surrounding prose. The body is a full block sequence — quoted material
/// in real papers includes lists and display math, not just prose.
final class QuoteBlock extends DocBlock {
  const QuoteBlock(this.children);

  final List<DocBlock> children;
}

/// A `definition`/`theorem`/`lemma`/... environment (standard amsthm names
/// plus the paper's own `\newtheorem`/`\newframedtheorem` declarations).
/// [number] comes from real counter modeling over the whole document (see
/// [_collectReferences]); it is null for proofs, which LaTeX leaves
/// unnumbered.
final class TheoremBlock extends DocBlock {
  const TheoremBlock({
    required this.noun,
    this.number,
    this.title,
    required this.body,
  });

  final String noun;
  final String? number;
  final List<DocInline>? title;

  /// A full block sequence: proofs and definitions routinely contain
  /// `align*` blocks and enumerated case analyses, not just prose.
  final List<DocBlock> body;
}

/// One cell of a [TableBlock] row. [colSpan] > 1 comes from
/// `\multicolumn{n}{spec}{content}`.
final class TableCellData {
  const TableCellData(this.spans, {this.colSpan = 1});

  final List<DocInline> spans;
  final int colSpan;
}

/// A `tabular`/`tabular*`/`longtable` environment, reduced to its cell
/// grid: rule commands (`\hline`, booktabs rules) and the column spec are
/// layout hints this renderer standardizes away.
final class TableBlock extends DocBlock {
  const TableBlock(this.rows);

  final List<List<TableCellData>> rows;
}

/// A `center` environment (or float content): children shown centered.
final class CenterBlock extends DocBlock {
  const CenterBlock(this.children);

  final List<DocBlock> children;
}

/// An `mdframed` environment: children in a plain framed box.
final class FramedBlock extends DocBlock {
  const FramedBlock(this.children);

  final List<DocBlock> children;
}

/// A `\caption{...}` inside a float. [label] is the resolved "Figure 2" /
/// "Table 1" prefix, already numbered by the parser's per-kind counter,
/// or empty for an unnumbered `\caption*`.
final class CaptionBlock extends DocBlock {
  const CaptionBlock(this.label, this.spans);

  final String label;
  final List<DocInline> spans;
}

/// A drawing environment (`tikzpicture`, `tikzcd`) this renderer cannot
/// draw: shown as an explicit placeholder rather than leaked source.
final class DiagramBlock extends DocBlock {
  const DiagramBlock(this.kind, this.code);

  final String kind;
  final String code;
}

/// A `tikzpicture` whose whole body fits the interpreter's subset (see
/// `tikz_diagram.dart`): drawn for real. Pictures outside the subset stay
/// [DiagramBlock] placeholders.
final class TikzDiagramBlock extends DocBlock {
  const TikzDiagramBlock(this.diagram);

  final TikzDiagram diagram;
}

/// One `\footnote{...}`, collected during parsing and appended to the end
/// of the document; the marker at the call site is superscript digits.
final class FootnoteBlock extends DocBlock {
  const FootnoteBlock(this.number, this.spans);

  final int number;
  final List<DocInline> spans;
}

/// One run of inline content inside a paragraph, heading, or list item.
sealed class DocInline {
  const DocInline();
}

final class TextRun extends DocInline {
  const TextRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.monospace = false,
    this.underline = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool monospace;
  final bool underline;
}

final class InlineMath extends DocInline {
  const InlineMath(
    this.latex, {
    this.sourceStart,
    this.sourceEnd,
    this.latexSourceMap,
  });

  final String latex;

  /// Code-unit span of the whole construct (delimiters included) in the
  /// original document source, when known (null only when [parseInline] is
  /// called without a source map).
  final int? sourceStart;
  final int? sourceEnd;

  /// `latexSourceMap[i]` is the original-source index of `latex[i]`, when
  /// known (see [DisplayMathBlock.latexSourceMap]).
  final List<int>? latexSourceMap;
}

/// Math environments RaTeX lays out natively when passed whole.
const _mathEnvironments = {
  'equation',
  'equation*',
  'align',
  'align*',
  'alignat',
  'alignat*',
  'gather',
  'gather*',
  // Not laid out by RaTeX; see _portableMathEnvironment.
  'multline',
  'multline*',
  'eqnarray',
  'eqnarray*',
  'flalign',
  'flalign*',
  'DPalign',
  'DPalign*',
  'DPgather',
  'DPgather*',
};

/// Rewrites the display environments RaTeX does not lay out into ones it
/// does, carrying the per-character source map along so engine errors still
/// point at the original text. Text the rewrite adds maps to the source of
/// the `\begin` or `\end` it stands in for.
///
/// * `multline` becomes one numbered `equation` around `gathered`: a single
///   number, its lines centred rather than staggered.
/// * `eqnarray` becomes `align`: each row's `a & = & b` loses its second `&`,
///   giving align's right/left pair `a &= b`.
/// * `flalign` and Distributed Proofreaders' `DPalign` become `align`, without
///   the flush margins; `DPgather` becomes `gather`.
({String latex, List<int> map}) _portableMathEnvironment(
  String name,
  String latex,
  List<int> map,
) {
  final star = name.endsWith('*') ? '*' : '';
  final base = name.replaceFirst('*', '');
  final begin = '\\begin{$name}';
  final end = '\\end{$name}';
  if (!latex.startsWith(begin) ||
      !latex.endsWith(end) ||
      map.length != latex.length ||
      !const {
        'multline',
        'eqnarray',
        'flalign',
        'DPalign',
        'DPgather',
      }.contains(base)) {
    final unlabeled = _dropLabels(latex, map);
    final normalized = _normalizeDpMath(unlabeled.latex, unlabeled.map);
    return (latex: normalized.latex, map: normalized.map!);
  }
  var bodyStart = begin.length;
  final bodyEnd = latex.length - end.length;
  if ((base == 'DPalign' || base == 'DPgather') &&
      bodyStart < bodyEnd &&
      latex[bodyStart] == '[') {
    final close = _closeBracket(latex, bodyStart);
    if (close > bodyStart &&
        close < bodyEnd &&
        !latex.substring(bodyStart, close).contains('\n')) {
      bodyStart = close + 1;
    }
  }
  final out = StringBuffer();
  final outMap = <int>[];
  void synthetic(String text, int source) {
    out.write(text);
    outMap.addAll(List<int>.filled(text.length, source));
  }

  void copy(int from, int to, {Set<int> skip = const {}}) {
    for (var k = from; k < to; k++) {
      if (skip.contains(k)) continue;
      out.write(latex[k]);
      outMap.add(map[k]);
    }
  }

  switch (base) {
    case 'multline':
      synthetic('\\begin{equation$star}\\begin{gathered}', map[0]);
      copy(bodyStart, bodyEnd);
      synthetic('\\end{gathered}\\end{equation$star}', map[bodyEnd]);
    case 'eqnarray':
      synthetic('\\begin{align$star}', map[0]);
      copy(
        bodyStart,
        bodyEnd,
        skip: _secondColumnSeparators(latex, bodyStart, bodyEnd),
      );
      synthetic('\\end{align$star}', map[bodyEnd]);
    case 'DPgather':
      synthetic('\\begin{gather$star}', map[0]);
      copy(bodyStart, bodyEnd);
      synthetic('\\end{gather$star}', map[bodyEnd]);
    default:
      synthetic('\\begin{align$star}', map[0]);
      copy(bodyStart, bodyEnd);
      synthetic('\\end{align$star}', map[bodyEnd]);
  }
  final unlabeled = _dropLabels(out.toString(), outMap);
  final normalized = _normalizeDpMath(unlabeled.latex, unlabeled.map);
  return (latex: normalized.latex, map: normalized.map!);
}

/// Removes `\label{...}` from display math, with its source map: the label
/// prints nothing, and RaTeX does not define it. References to it were
/// already collected from the source.
({String latex, List<int> map}) _dropLabels(String latex, List<int> map) {
  if (!latex.contains(r'\label') || map.length != latex.length) {
    return (latex: latex, map: map);
  }
  final out = StringBuffer();
  final outMap = <int>[];
  var copied = 0;
  for (final m in RegExp(r'\\label\{[^{}]*\}').allMatches(latex)) {
    out.write(latex.substring(copied, m.start));
    outMap.addAll(map.sublist(copied, m.start));
    copied = m.end;
  }
  out.write(latex.substring(copied));
  outMap.addAll(map.sublist(copied));
  return (latex: out.toString(), map: outMap);
}

/// Offsets of the second top-level `&` in each `\\`-separated row of
/// `latex[from, to)`, ignoring braces, escaped `\&` and nested environments.
Set<int> _secondColumnSeparators(String latex, int from, int to) {
  final result = <int>{};
  var braces = 0;
  var environments = 0;
  var separators = 0;
  var i = from;
  while (i < to) {
    final char = latex[i];
    if (latex.startsWith('\\begin{', i)) {
      environments++;
      i += 7;
    } else if (latex.startsWith('\\end{', i)) {
      environments--;
      i += 5;
    } else if (char == '\\') {
      if (i + 1 < to &&
          latex[i + 1] == '\\' &&
          braces == 0 &&
          environments == 0) {
        separators = 0;
      }
      i += 2;
    } else {
      if (char == '{') braces++;
      if (char == '}') braces--;
      if (char == '&' && braces == 0 && environments == 0) {
        separators++;
        if (separators == 2) result.add(i);
      }
      i++;
    }
  }
  return result;
}

/// Verbatim-like environments captured as a whole [CodeBlock]; kept in sync
/// with [_verbatimEnvironmentRe] above, which shields their `%` characters
/// from comment-stripping.
const _codeEnvironments = {
  'lstlisting',
  'verbatim',
  'Verbatim',
  'minted',
  'alltt',
  'PGtext',
};

/// `amsthm`-style theorem environments captured as a [TheoremBlock], mapped
/// to the noun their number is announced with. Includes standard amsthm
/// names and the capitalized theorem environments used in Project Gutenberg /
/// Distributed Proofreaders textbooks (Hardy, Wentworth).
const _theoremEnvironmentNouns = {
  'definition': 'Definition',
  'defn': 'Definition',
  'Definition': 'Definition',
  'Definitions': 'Definition',
  'Defn': 'Definition',
  'theorem': 'Theorem',
  'thm': 'Theorem',
  'Theorem': 'Theorem',
  'ParTheorem': 'Theorem',
  'lemma': 'Lemma',
  'lem': 'Lemma',
  'corollary': 'Corollary',
  'cor': 'Corollary',
  'Corollary': 'Corollary',
  'Cor': 'Corollary',
  'proposition': 'Proposition',
  'prop': 'Proposition',
  'remark': 'Remark',
  'rem': 'Remark',
  'Remark': 'Remark',
  'Result': 'Result',
  'Soln': 'Solution',
  'Construction': 'Construction',
  'claim': 'Claim',
  'observation': 'Observation',
  'example': 'Example',
  // \begin{proof} is unnumbered even when this map's general machinery
  // finds a \label inside it (rare) — see the noun == 'Proof' special case
  // in document_view.dart, which italicizes the label and appends a QED
  // mark instead of bolding a number.
  'proof': 'Proof',
};

/// What `\ref`/`\cref`/`\Cref` print for one `\label`: a resolved number
/// (`3.2`) and the noun cleveref would use (`section`, `definition`, ...).
class LabelInfo {
  const LabelInfo(this.number, this.noun);

  final String number;
  final String noun;
}

/// Maps a label's namespace prefix (the part before its first `:` — `sec:`,
/// `def:`, `eq:`, `fig:`, by LaTeX convention) to the noun `\cref` prints.
/// A prefix outside this table still gets its own sequential counter (see
/// [_collectReferences]); it just prints as a generic "item".
const _labelPrefixNouns = {
  'sec': 'section',
  'subsec': 'section',
  'ssec': 'section',
  'def': 'definition',
  'lem': 'lemma',
  'thm': 'theorem',
  'cor': 'corollary',
  'prop': 'proposition',
  'eq': 'equation',
  'eqn': 'equation',
  'fig': 'figure',
  'table': 'table',
  'tab': 'table',
  'alg': 'algorithm',
  'oracle': 'oracle',
  'game': 'game',
  'app': 'appendix',
};

/// One theorem-like environment's numbering behavior: the noun its number
/// is announced with, which counter it steps (shared counters come from
/// `\newtheorem{env}[shared]{Noun}`), and the sectioning counter it resets
/// within (`\newtheorem{env}{Noun}[section]`), if any.
class TheoremEnvSpec {
  const TheoremEnvSpec(
    this.noun,
    this.counter,
    this.within, {
    this.tcolorbox = false,
  });

  final String noun;

  /// Empty for `\newtheorem*`, whose environments are not numbered.
  final String counter;
  final String? within;

  /// Declared with tcolorbox's `\newtcbtheorem`, whose environments take a
  /// required `{title}{label}` pair after `\begin{name}`.
  final bool tcolorbox;
}

/// `\newtheorem`/`\newframedtheorem`/`\newtcbtheorem` declarations anywhere
/// in [text], mapped by environment name.
Map<String, TheoremEnvSpec> _parseTheoremDecls(String text) {
  final specs = <String, TheoremEnvSpec>{};
  final decl = RegExp(
    r'\\new(?:framed)?theorem(\*?)\{([^}]+)\}'
    r'(?:\[([^\]]+)\])?\{([^}]+)\}(?:\[([^\]]+)\])?',
  );
  for (final m in decl.allMatches(text)) {
    final env = m.group(2)!.trim();
    final unnumbered = m.group(1) == '*';
    specs[env] = TheoremEnvSpec(
      m.group(4)!.trim(),
      unnumbered ? '' : m.group(3)?.trim() ?? env,
      m.group(5)?.trim(),
    );
  }
  // \newtcbtheorem[options]{name}{Display}{style}{prefix}: numbered on its
  // own counter, within a section when the options say so.
  final tcb = RegExp(
    r'\\newtcbtheorem\s*(?:\[([^\]]*)\])?\s*\{([^}]+)\}\s*\{([^}]+)\}',
  );
  for (final m in tcb.allMatches(text)) {
    final env = m.group(2)!.trim();
    final within = RegExp(
      r'number within\s*=\s*(\w+)',
    ).firstMatch(m.group(1) ?? '')?.group(1);
    specs[env] = TheoremEnvSpec(
      m.group(3)!.trim(),
      env,
      within,
      tcolorbox: true,
    );
  }
  return specs;
}

/// Numbering specs for every theorem-like environment: the paper's own
/// declarations layered over defaults for the standard amsthm names (flat,
/// one counter per noun so `thm` and `theorem` count together).
Map<String, TheoremEnvSpec> _theoremEnvSpecs(String text) {
  return {
    for (final entry in _theoremEnvironmentNouns.entries)
      entry.key: TheoremEnvSpec(entry.value, 'noun:${entry.value}', null),
    ..._parseTheoremDecls(text),
  };
}

/// Scans [text] (the comment-stripped document body; [map] carries its
/// characters back to the original source) once for everything a reference
/// needs: `\section`-family headings (their real, dotted numbers),
/// theorem-like environments (numbered by real counter modeling over
/// [envs]), `\label` declarations, and `\bibitem` declarations inside
/// `\begin{thebibliography}` (numbered in declaration order — the numeric
/// bibliography style all of these papers use).
///
/// A `\label` inside an open theorem environment resolves to that
/// environment's number, like LaTeX's `\refstepcounter` machinery. Labels
/// outside any theorem (equations, figures, tables) are approximated by
/// grouping labels by their naming prefix and counting each group in order
/// of appearance — real papers consistently prefix labels by kind (`eq:`,
/// `fig:`, ...), so this recovers the right numbers without modeling every
/// float and equation counter.
///
/// [theoremNumbers] maps the *original-source* offset of each numbered
/// theorem environment's `\begin` to its resolved number, so the block
/// parser can show the same number the references resolve to.
({
  Map<String, LabelInfo> labels,
  Map<String, int> citations,
  Map<int, String> theoremNumbers,
})
_collectReferences(
  String text,
  List<int> map,
  Map<String, TheoremEnvSpec> envs,
) {
  final labels = <String, LabelInfo>{};
  final citations = <String, int>{};
  final theoremNumbers = <int, String>{};
  final sectionCounters = [0, 0, 0];
  final groupCounters = <String, int>{};
  final counters = <String, int>{};
  // A shared counter (\newtheorem{conj}[resul]{...}) inherits the owning
  // declaration's [within] formatting and reset behavior.
  final counterWithin = <String, String?>{
    for (final entry in envs.entries)
      if (entry.value.counter == entry.key) entry.key: entry.value.within,
  };
  // Innermost-last open theorem environments: (env name, noun, number).
  final open = <(String, String, String?)>[];
  var bibCount = 0;

  final marker = RegExp(
    r'\\((?:sub){0,2})section(\*?)(?:\s*\[[^\]]*\])?\s*\{'
    r'|\\label\{([^}]*)\}'
    r'|\\bibitem(?:\[[^\]]*\])?\{([^}]*)\}'
    r'|\\begin\{([a-zA-Z*]+)\}'
    r'|\\end\{([a-zA-Z*]+)\}',
  );
  for (final m in marker.allMatches(text)) {
    final bibKey = m.group(4);
    final labelName = m.group(3);
    final beginEnv = m.group(5);
    final endEnv = m.group(6);
    if (bibKey != null) {
      bibCount++;
      citations[bibKey] = bibCount;
    } else if (beginEnv != null) {
      final spec = envs[beginEnv];
      if (spec == null) continue;
      if (spec.noun == 'Proof' || spec.counter.isEmpty) {
        open.add((beginEnv, spec.noun, null));
        continue;
      }
      final count = (counters[spec.counter] ?? 0) + 1;
      counters[spec.counter] = count;
      final within = counterWithin.containsKey(spec.counter)
          ? counterWithin[spec.counter]
          : spec.within;
      final number = switch (within) {
        'section' => '${sectionCounters[0]}.$count',
        'subsection' => '${sectionCounters[0]}.${sectionCounters[1]}.$count',
        _ => '$count',
      };
      theoremNumbers[map[m.start]] = number;
      open.add((beginEnv, spec.noun, number));
    } else if (endEnv != null) {
      final at = open.lastIndexWhere((e) => e.$1 == endEnv);
      if (at >= 0) open.removeAt(at);
    } else if (labelName != null) {
      final colon = labelName.indexOf(':');
      final prefix = colon > 0 ? labelName.substring(0, colon) : '';
      if (prefix == 'sec' || prefix == 'subsec' || prefix == 'ssec') {
        final depth = sectionCounters.lastIndexWhere((c) => c > 0);
        final number = depth < 0
            ? '?'
            : sectionCounters.sublist(0, depth + 1).join('.');
        labels[labelName] = LabelInfo(number, 'section');
      } else if (open.isNotEmpty &&
          open.last.$3 != null &&
          prefix != 'eq' &&
          prefix != 'eqn') {
        // Inside a theorem environment, \label picks up the theorem's
        // number — except equation labels, which step their own counter.
        labels[labelName] = LabelInfo(
          open.last.$3!,
          open.last.$2.toLowerCase(),
        );
      } else {
        final noun = _labelPrefixNouns[prefix] ?? 'item';
        final count = (groupCounters[prefix] ?? 0) + 1;
        groupCounters[prefix] = count;
        labels[labelName] = LabelInfo('$count', noun);
      }
    } else {
      // Starred sections are unnumbered and step no counter.
      if (m.group(2) == '*') continue;
      final level = m.group(1)!.length ~/ 3;
      sectionCounters[level]++;
      for (var i = level + 1; i < sectionCounters.length; i++) {
        sectionCounters[i] = 0;
      }
      // \newtheorem{env}{Noun}[section]: the counter restarts with the
      // sectioning counter it's declared within.
      for (final spec in envs.values) {
        final within = counterWithin.containsKey(spec.counter)
            ? counterWithin[spec.counter]
            : spec.within;
        if ((within == 'section' && level == 0) ||
            (within == 'subsection' && level <= 1)) {
          counters.remove(spec.counter);
        }
      }
    }
  }
  return (labels: labels, citations: citations, theoremNumbers: theoremNumbers);
}

/// Replaces `\ref`/`\eqref`/`\cref`/`\Cref`/`\cite` with resolved text and
/// drops `\label` entirely (a `\label` itself prints nothing in LaTeX
/// either). An unresolved target renders as `??`, matching what LaTeX
/// prints for a `\ref` with no matching `\label`.
({String text, List<int>? map}) _resolveReferences(
  String text,
  List<int>? map,
  Map<String, LabelInfo> labels,
  Map<String, int> citations,
) {
  // doesn't also bail when labels/citations are both empty: an
  // undefined \ref must still render as "??" (matching real LaTeX), not
  // leak its raw source.
  if (!text.contains(r'\')) return (text: text, map: map);
  // Each replacement maps to the source of the command it replaces, so
  // math elsewhere in the paragraph keeps its exact source position.
  final out = StringBuffer();
  final outMap = map == null ? null : <int>[];
  var copied = 0;
  for (final m in _referencePattern.allMatches(text)) {
    out.write(text.substring(copied, m.start));
    outMap?.addAll(map!.sublist(copied, m.start));
    final replacement = _referenceText(m, labels, citations);
    out.write(replacement);
    outMap?.addAll(List<int>.filled(replacement.length, map![m.start]));
    copied = m.end;
  }
  out.write(text.substring(copied));
  outMap?.addAll(map!.sublist(copied));
  return (text: out.toString(), map: outMap);
}

final _referencePattern = RegExp(
  r'\\label\{[^}]*\}'
  r'|\\eqref\{([^}]*)\}'
  r'|\\([Cc]ref|[Aa]utoref)\{([^}]*)\}'
  r'|\\ref\{([^}]*)\}'
  r'|\\pageref\{[^}]*\}'
  r'|\\cite[tp]?\*?(?:\s*\[([^\]]*)\])?(?:\s*\[([^\]]*)\])?\s*\{([^}]*)\}',
);

/// The text one [_referencePattern] match stands for.
String _referenceText(
  Match m,
  Map<String, LabelInfo> labels,
  Map<String, int> citations,
) {
  final whole = m.group(0)!;
  if (whole.startsWith(r'\label')) return '';
  // Page numbers only exist once the browser paginates a print, so like
  // a first LaTeX run the reference shows as unresolved.
  if (whole.startsWith(r'\pageref')) return '??';
  final eqrefTarget = m.group(1);
  final crefCommand = m.group(2);
  final refTarget = m.group(4);
  if (eqrefTarget != null) {
    return '(${labels[eqrefTarget]?.number ?? '??'})';
  }
  if (crefCommand != null) {
    return _namedReferences(
      m.group(3)!,
      labels,
      capitalize: crefCommand != 'cref',
    );
  }
  if (refTarget != null) {
    return labels[refTarget]?.number ?? '??';
  }
  // natbib: one optional argument is a note after the numbers; two are a
  // note before and a note after.
  final first = m.group(5);
  final second = m.group(6);
  final before = second != null ? first : null;
  final after = second ?? first;
  final numbers = m
      .group(7)!
      .split(',')
      .map((key) => citations[key.trim()]?.toString() ?? '?')
      .join(', ');
  final pre = before != null && before.trim().isNotEmpty ? '$before ' : '';
  final post = after != null && after.trim().isNotEmpty ? ', $after' : '';
  return '[$pre$numbers$post]';
}

/// `\cref`/`\Cref`/`\autoref` text for one or more comma-separated
/// [targets]: "theorem 2", or for several of one kind "theorems 2 and 3",
/// otherwise each named in turn. Unknown targets read "??".
String _namedReferences(
  String targets,
  Map<String, LabelInfo> labels, {
  required bool capitalize,
}) {
  String cased(String noun) => capitalize && noun.isNotEmpty
      ? noun[0].toUpperCase() + noun.substring(1)
      : noun;
  final keys = [
    for (final key in targets.split(','))
      if (key.trim().isNotEmpty) key.trim(),
  ];
  final infos = [for (final key in keys) labels[key]];
  if (infos.isEmpty) return '??';
  final noun = infos.first?.noun;
  if (infos.length > 1 &&
      noun != null &&
      noun.isNotEmpty &&
      infos.every((info) => info != null && info.noun == noun)) {
    return '${cased(_plural(noun))} '
        '${_listJoin([for (final info in infos) info!.number])}';
  }
  return _listJoin([
    for (final info in infos)
      if (info == null)
        '??'
      else if (info.noun.isEmpty)
        info.number
      else
        '${cased(info.noun)} ${info.number}',
  ]);
}

String _plural(String noun) {
  if (noun == 'appendix') return 'appendices';
  if (RegExp(r'[^aeiou]y$').hasMatch(noun)) {
    return '${noun.substring(0, noun.length - 1)}ies';
  }
  if (RegExp(r'(s|x|ch|sh)$').hasMatch(noun)) return '${noun}es';
  return '${noun}s';
}

/// "a", "a and b", "a, b and c".
String _listJoin(List<String> items) => items.length <= 2
    ? items.join(' and ')
    : '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';

/// Parses [source] into document blocks. Lenient by construction: malformed
/// input degrades to plain text rather than failing.
List<DocBlock> parseLatexDocument(String source) {
  // Normalize line endings first: CRLF/CR would defeat the blank-line
  // paragraph detection below. Both passes carry a position map back to
  // [source] so math constructs get exact editor spans.
  final normalized = _normalizeLineEndings(source);
  final stripped = _stripComments(normalized.text, normalized.map);
  var text = stripped.text;
  var map = stripped.map;
  // Scanned from the full stripped text (preamble included, before the
  // \begin{document} slice below drops it) so preamble-declared macros and
  // \newtheorem declarations are seen; see _expandTextMacros.
  final macros = _parseMacroDefs(stripped.text);
  final theoremEnvs = _theoremEnvSpecs(stripped.text);

  final title = _argOf(text, stripped.map, r'\title');
  final author = _argOf(text, stripped.map, r'\author');
  final date = _argOf(text, stripped.map, r'\date');

  // Work on the document body when a document environment is present. The
  // end marker only counts after the begin marker (a stray earlier
  // \end{document} must not produce an inverted range).
  final beginDoc = text.indexOf(r'\begin{document}');
  if (beginDoc >= 0) {
    final bodyStart = beginDoc + r'\begin{document}'.length;
    final endDoc = text.indexOf(r'\end{document}', bodyStart);
    final bodyEnd = endDoc >= 0 ? endDoc : text.length;
    text = text.substring(bodyStart, bodyEnd);
    map = map.sublist(bodyStart, bodyEnd);
  }

  // xcolor's `{\rowcolors{n}{odd}{even} \begin{tabular}...}` scopes the
  // stripes with a group, which would otherwise turn the table into prose.
  // Blanking the group's braces and the declaration keeps every offset.
  text = _blankRowcolorGroups(text);

  // References are collected over the body only: a \begin{theorem} inside
  // a preamble \newcommand definition is a template, not an instance, and
  // must not step the theorem counters.
  final references = _collectReferences(text, map, theoremEnvs);
  final labels = references.labels;
  final citations = references.citations;

  // Footnotes are spliced out before block parsing: the call site keeps a
  // superscript-digit marker and the bodies render as end notes, so a
  // \footnote deep inside any environment still surfaces.
  final footnoteBodies = <({String text, List<int> map})>[];
  final spliced = _extractFootnotes(text, map, footnoteBodies);
  text = spliced.text;
  map = spliced.map;

  final parser = _BlockParser(
    macros: macros,
    labels: labels,
    citations: citations,
    theoremEnvs: theoremEnvs,
    theoremNumbers: references.theoremNumbers,
    title: title,
    author: author,
    date: date,
  );
  final blocks = parser.parse(text, map);
  for (final (index, note) in footnoteBodies.indexed) {
    blocks.add(FootnoteBlock(index + 1, parser._inline(note.text, note.map)));
  }
  return blocks;
}

const _superscriptDigits = '⁰¹²³⁴⁵⁶⁷⁸⁹';

String _superscriptNumber(int n) =>
    n.toString().split('').map((d) => _superscriptDigits[int.parse(d)]).join();

/// Splices every `\footnote{...}` (and its optional `[number]`) out of
/// [text], leaving a superscript-digit marker mapped back to the
/// `\footnote` call site, and collects the bodies (with their own source
/// maps) into [out].
({String text, List<int> map}) _extractFootnotes(
  String text,
  List<int> map,
  List<({String text, List<int> map})> out,
) {
  if (!text.contains(r'\footnote')) return (text: text, map: map);
  final buf = StringBuffer();
  final outMap = <int>[];
  final marker = RegExp(r'\\footnote(?:text)?(?![a-zA-Z])');
  var i = 0;
  while (i < text.length) {
    if (text[i] == r'\' && text.startsWith(r'\\', i)) {
      buf.write(r'\\');
      outMap
        ..add(map[i])
        ..add(map[i + 1]);
      i += 2;
      continue;
    }
    final m = marker.matchAsPrefix(text, i);
    if (m == null) {
      buf.write(text[i]);
      outMap.add(map[i]);
      i++;
      continue;
    }
    var at = _skipSpaces(text, m.end);
    if (at < text.length && text[at] == '[') {
      final close = _closeBracket(text, at);
      if (close > 0) at = _skipSpaces(text, close + 1);
    }
    final arg = at < text.length && text[at] == '{'
        ? _balancedArg(text, at)
        : null;
    if (arg == null) {
      buf.write(text[i]);
      outMap.add(map[i]);
      i++;
      continue;
    }
    out.add((text: arg.$1, map: map.sublist(at + 1, at + 1 + arg.$1.length)));
    for (final unit in _superscriptNumber(out.length).codeUnits) {
      buf.writeCharCode(unit);
      outMap.add(map[i]);
    }
    i = arg.$2;
  }
  return (text: buf.toString(), map: outMap);
}

/// The block-level parse loop, recursive so that environments whose bodies
/// are themselves block sequences (theorems, quotes, list items) render
/// nested display math and lists instead of leaking them as raw text.
class _BlockParser {
  _BlockParser({
    required this.macros,
    required this.labels,
    required this.citations,
    this.theoremEnvs = const {},
    this.theoremNumbers = const {},
    this.title,
    this.author,
    this.date,
  });

  final Map<String, MacroDefinition> macros;
  final Map<String, LabelInfo> labels;
  final Map<String, int> citations;

  /// Theorem-like environments (standard amsthm names plus the paper's own
  /// `\newtheorem`/`\newframedtheorem` declarations) and, keyed by
  /// original-source offset of each instance's `\begin`, the number the
  /// counter model assigned it (see [_collectReferences]).
  final Map<String, TheoremEnvSpec> theoremEnvs;
  final Map<int, String> theoremNumbers;
  final ({String value, List<int> sourceMap})? title;
  final ({String value, List<int> sourceMap})? author;
  final ({String value, List<int> sourceMap})? date;

  /// Enclosing float kinds ("Figure", "Table", ...) while parsing float
  /// bodies, so a \caption knows which counter it advances.
  final List<String> _floatStack = [];

  /// Captions seen so far per kind, in document order — how LaTeX numbers
  /// figures and tables.
  final Map<String, int> _captionCounts = {};

  List<DocInline> _inline(String content, List<int>? sourceMap) {
    return parseInline(
      content,
      macros: macros,
      labels: labels,
      citations: citations,
      sourceMap: sourceMap,
    );
  }

  /// Parses one block sequence. [map] carries each character of [text] back
  /// to the original document source (see [parseLatexDocument]).
  List<DocBlock> parse(String text, List<int> map) {
    final blocks = <DocBlock>[];
    final paragraph = StringBuffer();
    // Stripped-text index of the first character in the buffer. Everything a
    // paragraph accumulates is contiguous in the stripped text (block
    // constructs flush before consuming), so one start index suffices.
    var paragraphStart = -1;

    void writeParagraph(int at, String chunk) {
      if (paragraph.isEmpty) paragraphStart = at;
      paragraph.write(chunk);
    }

    void flushParagraph() {
      final raw = paragraph.toString();
      paragraph.clear();
      final content = raw.trim();
      if (content.isEmpty) return;
      final leading = raw.length - raw.trimLeft().length;
      final start = paragraphStart + leading;
      final spans = _inline(
        content,
        map.sublist(start, start + content.length),
      );
      if (spans.isNotEmpty) blocks.add(ParagraphBlock(spans));
    }

    var i = 0;
    while (i < text.length) {
      // Blank line: paragraph boundary.
      final blank = RegExp(r'\n[ \t]*\n').matchAsPrefix(text, i);
      if (blank != null) {
        flushParagraph();
        i = blank.end;
        continue;
      }

      // Escape pairs, consumed before any delimiter matching so that the
      // second backslash of `\\[2pt]` never opens `\[` display math and an
      // escaped dollar in `\$$x$` never opens `$$`. The pairs pass through
      // verbatim; parseInline interprets them later.
      if (text.startsWith(r'\\', i) ||
          (text[i] == r'\' &&
              i + 1 < text.length &&
              r'$%&_{}#'.contains(text[i + 1]))) {
        writeParagraph(i, text.substring(i, i + 2));
        i += 2;
        continue;
      }

      // Display math: $$...$$ and \[...\].
      final dollars = _delimited(text, i, r'$$', r'$$');
      if (dollars != null) {
        flushParagraph();
        final normalized = _normalizeDpMath(
          dollars.$1.trim(),
          _trimmedSlice(map, text, i + 2, dollars.$2 - 2),
        );
        blocks.add(
          DisplayMathBlock(
            normalized.latex,
            sourceStart: map[i],
            sourceEnd: _spanEnd(map, dollars.$2),
            latexSourceMap: normalized.map,
          ),
        );
        i = dollars.$2;
        continue;
      }
      // A single $ opens inline math; consume the whole span verbatim into
      // the paragraph (parseInline interprets it later). Without this, the
      // adjacent closers/openers in '$a$$b$' would read as a $$ display
      // opener and swallow the rest of the document.
      if (text.startsWith(r'$', i)) {
        final inline = _delimited(text, i, r'$', r'$');
        if (inline != null) {
          writeParagraph(i, text.substring(i, inline.$2));
          i = inline.$2;
          continue;
        }
      }
      final bracket = _delimited(text, i, r'\[', r'\]');
      if (bracket != null) {
        flushParagraph();
        final normalized = _normalizeDpMath(
          bracket.$1.trim(),
          _trimmedSlice(map, text, i + 2, bracket.$2 - 2),
        );
        blocks.add(
          DisplayMathBlock(
            normalized.latex,
            sourceStart: map[i],
            sourceEnd: _spanEnd(map, bracket.$2),
            latexSourceMap: normalized.map,
          ),
        );
        i = bracket.$2;
        continue;
      }

      // Environments: math ones become display blocks, lists become lists.
      final env = RegExp(r'\\begin\{([a-zA-Z*]+)\}').matchAsPrefix(text, i);
      if (env != null) {
        final name = env.group(1)!;
        final end = _matchingEnvEnd(text, name, env.end);
        if (end >= 0) {
          final body = text.substring(env.end, end);
          final next = end + '\\end{$name}'.length;
          if (_mathEnvironments.contains(name)) {
            flushParagraph();
            final portable = _portableMathEnvironment(
              name,
              text.substring(i, next).trim(),
              _trimmedSlice(map, text, i, next),
            );
            blocks.add(
              DisplayMathBlock(
                portable.latex,
                sourceStart: map[i],
                sourceEnd: _spanEnd(map, next),
                latexSourceMap: portable.map,
              ),
            );
            i = next;
            continue;
          }
          if (_codeEnvironments.contains(name)) {
            flushParagraph();
            var code = body;
            // A `[options]` group (lstlisting/minted) or minted's required
            // `{lang}` argument sits directly against `\begin{name}}`, with no
            // line break before it, so it can't be mistaken for a first line
            // of code that happens to start with `[` or `{`.
            final leadingOptions = RegExp(r'^\[[^\n]*\]').matchAsPrefix(code);
            if (leadingOptions != null) {
              code = code.substring(leadingOptions.end);
            }
            final leadingArg = RegExp(r'^\{[^\n{}]*\}').matchAsPrefix(code);
            if (leadingArg != null) code = code.substring(leadingArg.end);
            // The line break right after \begin{...} (and its trailing one
            // before \end{...}) is formatting, not code.
            if (code.startsWith('\n')) code = code.substring(1);
            if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
            blocks.add(CodeBlock(code));
            i = next;
            continue;
          }
          if (name == 'itemize' ||
              name == 'enumerate' ||
              name == 'description') {
            flushParagraph();
            // \item only, not \itemsep and friends, and only at this list's
            // own nesting depth — an \item inside a nested environment
            // belongs to that environment, not this list. Content before the
            // first \item (typically spacing commands like \itemsep0pt) is
            // not a bullet. Each item's body is a full recursive block parse,
            // so nested lists and display math render properly.
            final marks = _topLevelItemMarks(body);
            final items = <List<DocBlock>>[];
            for (var k = 0; k < marks.length; k++) {
              final segStart = marks[k].end;
              final segEnd = k + 1 < marks.length
                  ? marks[k + 1].start
                  : body.length;
              final label = _stripItemLabel(body.substring(segStart, segEnd));
              final segment = label.$1;
              if (segment.trim().isEmpty && label.$3 == null) continue;
              final start = env.end + segStart + label.$2;
              final itemBlocks = parse(
                segment,
                map.sublist(start, start + segment.length),
              );
              // \description's `[label]` is the item's required title, not an
              // optional override like itemize/enumerate's, so it's shown
              // (bolded) instead of being dropped — merged into the item's
              // first paragraph so it stays run-in.
              if (name == 'description' && label.$3 != null) {
                // The label is real LaTeX (papers put \texttt/custom macros
                // in there), parsed with bold as description labels are set.
                final labelRuns = <DocInline>[
                  ...parseInline(
                    label.$3!.trim(),
                    bold: true,
                    macros: macros,
                    labels: labels,
                    citations: citations,
                  ),
                  const TextRun(' '),
                ];
                if (itemBlocks.isNotEmpty &&
                    itemBlocks.first is ParagraphBlock) {
                  final first = itemBlocks.first as ParagraphBlock;
                  itemBlocks[0] = ParagraphBlock([
                    ...labelRuns,
                    ...first.spans,
                  ]);
                } else {
                  itemBlocks.insert(0, ParagraphBlock(labelRuns));
                }
              }
              items.add(itemBlocks);
            }
            if (items.isNotEmpty) {
              final style = switch (name) {
                'enumerate' => ListStyle.numbered,
                'description' => ListStyle.description,
                _ => ListStyle.bullet,
              };
              blocks.add(ListBlock(style: style, items: items));
            }
            i = next;
            continue;
          }
          if (name == 'thebibliography') {
            flushParagraph();
            var bibBody = body;
            var bibBodyStart = env.end;
            // Skip the required {widest-label} argument, e.g.
            // \begin{thebibliography}{99}.
            if (bibBody.startsWith('{')) {
              final arg = _balancedArg(bibBody, 0);
              if (arg != null) {
                bibBody = bibBody.substring(arg.$2);
                bibBodyStart += arg.$2;
              }
            }
            final marks = RegExp(
              r'\\bibitem(?:\[[^\]]*\])?\{([^}]*)\}',
            ).allMatches(bibBody).toList();
            final entries = <BibliographyEntry>[];
            for (var k = 0; k < marks.length; k++) {
              final key = marks[k].group(1)!;
              final segStart = marks[k].end;
              final segEnd = k + 1 < marks.length
                  ? marks[k + 1].start
                  : bibBody.length;
              final segment = bibBody.substring(segStart, segEnd);
              final leading = segment.length - segment.trimLeft().length;
              final trimmed = segment.trim();
              if (trimmed.isEmpty) continue;
              final start = bibBodyStart + segStart + leading;
              entries.add(
                BibliographyEntry(
                  number: citations[key] ?? (k + 1),
                  spans: _inline(
                    trimmed,
                    map.sublist(start, start + trimmed.length),
                  ),
                ),
              );
            }
            entries.sort((a, b) => a.number.compareTo(b.number));
            if (entries.isNotEmpty) blocks.add(BibliographyBlock(entries));
            i = next;
            continue;
          }
          if (name == 'quote' || name == 'quotation' || name == 'ToCPar') {
            flushParagraph();
            final children = parse(body, map.sublist(env.end, end));
            if (children.isNotEmpty) blocks.add(QuoteBlock(children));
            i = next;
            continue;
          }
          if (name == 'abstract') {
            flushParagraph();
            blocks.add(
              HeadingBlock(2, const [
                TextRun('Abstract', bold: true),
              ], sourceStart: map[i]),
            );
            blocks.addAll(parse(body, map.sublist(env.end, end)));
            i = next;
            continue;
          }
          // Floats: content parses in place (this renderer has no page
          // layout to float around), centered as floats conventionally are;
          // the [htbp] placement hint is dropped.
          const floatKinds = {
            'figure': 'Figure',
            'figure*': 'Figure',
            'wrapfigure': 'Figure',
            'table': 'Table',
            'table*': 'Table',
            // \DeclareCaptionType floats used by the FROSTLASS paper.
            'oracle': 'Oracle',
            'game': 'Game',
          };
          final floatKind = floatKinds[name];
          if (floatKind != null) {
            flushParagraph();
            var floatBody = body;
            var floatStart = env.end;
            if (floatBody.startsWith('[')) {
              final close = _closeBracket(floatBody, 0);
              if (close >= 0) {
                floatBody = floatBody.substring(close + 1);
                floatStart += close + 1;
              }
            }
            if (name == 'wrapfigure') {
              for (var a = 0; a < 2; a++) {
                final at = _skipSpaces(floatBody, 0);
                final arg = at < floatBody.length && floatBody[at] == '{'
                    ? _balancedArg(floatBody, at)
                    : null;
                if (arg == null) break;
                floatBody = floatBody.substring(arg.$2);
                floatStart += arg.$2;
              }
            }
            _floatStack.add(floatKind);
            final children = parse(
              floatBody,
              map.sublist(floatStart, floatStart + floatBody.length),
            );
            _floatStack.removeLast();
            if (children.isNotEmpty) blocks.add(CenterBlock(children));
            i = next;
            continue;
          }
          if (name == 'center') {
            flushParagraph();
            final children = parse(body, map.sublist(env.end, end));
            if (children.isNotEmpty) blocks.add(CenterBlock(children));
            i = next;
            continue;
          }
          // minipage/suboracle: a width-constrained box; the content parses
          // in place, the [pos]{width} arguments are layout hints.
          if (name == 'minipage' || name == 'suboracle') {
            flushParagraph();
            var boxBody = body;
            var boxStart = env.end;
            if (boxBody.startsWith('[')) {
              final close = _closeBracket(boxBody, 0);
              if (close >= 0) {
                boxBody = boxBody.substring(close + 1);
                boxStart += close + 1;
              }
            }
            final width = boxBody.startsWith('{')
                ? _balancedArg(boxBody, 0)
                : null;
            if (width != null) {
              boxBody = boxBody.substring(width.$2);
              boxStart += width.$2;
            }
            blocks.addAll(
              parse(boxBody, map.sublist(boxStart, boxStart + boxBody.length)),
            );
            i = next;
            continue;
          }
          if (name == 'multicols') {
            flushParagraph();
            var colBody = body;
            var colStart = env.end;
            final at = _skipSpaces(colBody, 0);
            final cols = at < colBody.length && colBody[at] == '{'
                ? _balancedArg(colBody, at)
                : null;
            if (cols != null) {
              colBody = colBody.substring(cols.$2);
              colStart += cols.$2;
            }
            final optAt = _skipSpaces(colBody, 0);
            if (optAt < colBody.length && colBody[optAt] == '[') {
              final close = _closeBracket(colBody, optAt);
              if (close >= 0) {
                colBody = colBody.substring(close + 1);
                colStart += close + 1;
              }
            }
            blocks.addAll(
              parse(colBody, map.sublist(colStart, colStart + colBody.length)),
            );
            i = next;
            continue;
          }
          if (name == 'changemargin') {
            flushParagraph();
            var marginBody = body;
            var marginStart = env.end;
            for (var a = 0; a < 2; a++) {
              final at = _skipSpaces(marginBody, 0);
              final arg = at < marginBody.length && marginBody[at] == '{'
                  ? _balancedArg(marginBody, at)
                  : null;
              if (arg == null) break;
              marginBody = marginBody.substring(arg.$2);
              marginStart += arg.$2;
            }
            blocks.addAll(
              parse(
                marginBody,
                map.sublist(marginStart, marginStart + marginBody.length),
              ),
            );
            i = next;
            continue;
          }
          if (name == 'Problems') {
            flushParagraph();
            var probBody = body;
            var probStart = env.end;
            if (probBody.startsWith('[')) {
              final close = _closeBracket(probBody, 0);
              if (close >= 0) {
                probBody = probBody.substring(close + 1);
                probStart += close + 1;
              }
            }
            blocks.addAll(
              parse(
                probBody,
                map.sublist(probStart, probStart + probBody.length),
              ),
            );
            i = next;
            continue;
          }
          if (name == 'Examples') {
            flushParagraph();
            var exBody = body;
            var exStart = env.end;
            final at = _skipSpaces(exBody, 0);
            final numArg = at < exBody.length && exBody[at] == '{'
                ? _balancedArg(exBody, at)
                : null;
            if (numArg != null) {
              final label = numArg.$1.trim();
              if (label.isNotEmpty) {
                blocks.add(HeadingBlock(3, _inline('Examples $label', null)));
              }
              exBody = exBody.substring(numArg.$2);
              exStart += numArg.$2;
            }
            blocks.addAll(
              parse(exBody, map.sublist(exStart, exStart + exBody.length)),
            );
            i = next;
            continue;
          }
          if (name == 'Answers') {
            flushParagraph();
            var ansBody = body;
            var ansStart = env.end;
            if (ansBody.startsWith('[')) {
              final close = _closeBracket(ansBody, 0);
              if (close >= 0) {
                ansBody = ansBody.substring(close + 1);
                ansStart += close + 1;
              }
            }
            final headerArgs = <String>[];
            for (var a = 0; a < 3; a++) {
              final at = _skipSpaces(ansBody, 0);
              final arg = at < ansBody.length && ansBody[at] == '{'
                  ? _balancedArg(ansBody, at)
                  : null;
              if (arg == null) break;
              headerArgs.add(arg.$1.trim());
              ansBody = ansBody.substring(arg.$2);
              ansStart += arg.$2;
            }
            if (headerArgs.isNotEmpty && headerArgs.first.isNotEmpty) {
              final subtitle = headerArgs.length > 1 && headerArgs[1].isNotEmpty
                  ? ' — ${headerArgs[1]}'
                  : '';
              blocks.add(
                HeadingBlock(
                  3,
                  _inline('Exercise ${headerArgs.first}$subtitle', null),
                ),
              );
            }
            blocks.addAll(
              parse(ansBody, map.sublist(ansStart, ansStart + ansBody.length)),
            );
            i = next;
            continue;
          }
          if (name == 'mdframed') {
            flushParagraph();
            var boxBody = body;
            var boxStart = env.end;
            if (boxBody.startsWith('[')) {
              final close = _closeBracket(boxBody, 0);
              if (close >= 0) {
                boxBody = boxBody.substring(close + 1);
                boxStart += close + 1;
              }
            }
            final children = parse(
              boxBody,
              map.sublist(boxStart, boxStart + boxBody.length),
            );
            if (children.isNotEmpty) blocks.add(FramedBlock(children));
            i = next;
            continue;
          }
          // appendices (the appendix package) wraps trailing sections, and
          // subequations groups display math under one number; neither adds
          // anything visible itself. Size/alignment wrappers in DP texts parse
          // their body in place as well.
          if (const {
            'appendices',
            'subequations',
            'SubProbs',
            'footnotesize',
            'small',
            'scriptsize',
            'normalsize',
            'large',
            'Large',
            'flushright',
            'flushleft',
            'titlepage',
          }.contains(name)) {
            flushParagraph();
            blocks.addAll(parse(body, map.sublist(env.end, end)));
            i = next;
            continue;
          }
          // changepage's adjustwidth{left}{right} only moves the margins.
          if (name == 'adjustwidth' || name == 'adjustwidth*') {
            flushParagraph();
            var at = env.end;
            for (var a = 0; a < 2; a++) {
              final arg = _balancedArg(text, _skipSpaces(text, at));
              if (arg == null || arg.$2 > end) break;
              at = arg.$2;
            }
            blocks.addAll(parse(text.substring(at, end), map.sublist(at, end)));
            i = next;
            continue;
          }
          if (name == 'tabular' || name == 'tabular*' || name == 'longtable') {
            flushParagraph();
            final table = _parseTabular(name, body);
            if (table != null) blocks.add(table);
            i = next;
            continue;
          }
          if (name == 'tikzpicture' || name == 'tikzcd') {
            flushParagraph();
            final diagram = name == 'tikzpicture'
                ? parseTikzDiagram(body)
                : null;
            blocks.add(
              diagram != null
                  ? TikzDiagramBlock(diagram)
                  : DiagramBlock(name, body.trim()),
            );
            i = next;
            continue;
          }
          final theoremNoun =
              theoremEnvs[name]?.noun ?? _theoremEnvironmentNouns[name];
          if (theoremNoun != null) {
            flushParagraph();
            var theoremBody = body;
            var theoremBodyStart = env.end;
            // An optional [Title], e.g. \begin{definition}[Random Oracle], or
            // ParTheorem's required {Title} argument in Project Gutenberg texts.
            List<DocInline>? title;
            if (theoremBody.startsWith('[')) {
              final close = _closeBracket(theoremBody, 0);
              if (close >= 0) {
                final titleText = theoremBody.substring(1, close);
                final titleStart = theoremBodyStart + 1;
                title = _inline(
                  titleText,
                  map.sublist(titleStart, titleStart + titleText.length),
                );
                theoremBody = theoremBody.substring(close + 1);
                theoremBodyStart += close + 1;
              }
            } else if ((name == 'ParTheorem' ||
                    (theoremEnvs[name]?.tcolorbox ?? false)) &&
                theoremBody.startsWith('{')) {
              final arg = _balancedArg(theoremBody, 0);
              if (arg != null) {
                final titleText = arg.$1;
                final titleStart = theoremBodyStart + 1;
                if (titleText.trim().isNotEmpty) {
                  title = _inline(
                    titleText,
                    map.sublist(titleStart, titleStart + titleText.length),
                  );
                }
                theoremBody = theoremBody.substring(arg.$2);
                theoremBodyStart += arg.$2;
                // tcolorbox's second argument is the label's suffix.
                if (theoremEnvs[name]?.tcolorbox ?? false) {
                  final skip = _skipSpaces(theoremBody, 0);
                  final label =
                      skip < theoremBody.length && theoremBody[skip] == '{'
                      ? _balancedArg(theoremBody, skip)
                      : null;
                  if (label != null) {
                    theoremBody = theoremBody.substring(label.$2);
                    theoremBodyStart += label.$2;
                  }
                }
              }
            }
            // The number the counter model assigned this instance (see
            // _collectReferences), keyed by the \begin's original-source
            // offset so it survives all the recursive slicing above; null
            // for proofs, which LaTeX leaves unnumbered.
            final number = theoremNumbers[map[i]];
            blocks.add(
              TheoremBlock(
                noun: theoremNoun,
                number: number,
                title: title,
                body: parse(
                  theoremBody,
                  map.sublist(
                    theoremBodyStart,
                    theoremBodyStart + theoremBody.length,
                  ),
                ),
              ),
            );
            i = next;
            continue;
          }
        }
        // Unknown or unterminated environment: fall through as text.
      }

      // \caption{...}: a numbered "Figure N:"/"Table N:" line, the kind
      // taken from the enclosing float (see _floatStack).
      // \caption*{...} (the caption package) is the same line unnumbered.
      final caption = RegExp(
        r'\\caption(\*?)(?![a-zA-Z])',
      ).matchAsPrefix(text, i);
      if (caption != null) {
        var at = _skipSpaces(text, caption.end);
        if (at < text.length && text[at] == '[') {
          final close = _closeBracket(text, at);
          if (close > 0) at = _skipSpaces(text, close + 1);
        }
        final arg = at < text.length && text[at] == '{'
            ? _balancedArg(text, at)
            : null;
        if (arg != null) {
          flushParagraph();
          var label = '';
          if (caption.group(1)!.isEmpty) {
            final kind = _floatStack.isNotEmpty ? _floatStack.last : 'Figure';
            final count = (_captionCounts[kind] ?? 0) + 1;
            _captionCounts[kind] = count;
            label = '$kind $count';
          }
          blocks.add(
            CaptionBlock(
              label,
              _inline(arg.$1, map.sublist(at + 1, at + 1 + arg.$1.length)),
            ),
          );
          i = arg.$2;
          continue;
        }
      }

      // Sections, chapters, Project Gutenberg structural headings, and
      // \maketitle, recognized at any position.
      // The optional [short] title is for the table of contents and
      // running heads; the heading itself shows the full {title}.
      final chapter = RegExp(
        r'\\(?:chapter\*?|AltChapter|ChapterStar)(?:\s*\[[^\]]*\])?\s*\{',
      ).matchAsPrefix(text, i);
      if (chapter != null) {
        final arg = _balancedArg(text, chapter.end - 1);
        if (arg != null) {
          flushParagraph();
          blocks.add(
            HeadingBlock(
              1,
              _inline(
                arg.$1,
                map.sublist(chapter.end, chapter.end + arg.$1.length),
              ),
              sourceStart: map[i],
            ),
          );
          i = arg.$2;
          continue;
        }
      }
      final dpChapter = RegExp(
        r'\\Chapter(?:\s*\[[^\]]*\])?\s*\{',
      ).matchAsPrefix(text, i);
      if (dpChapter != null) {
        final numArg = _balancedArg(text, dpChapter.end - 1);
        if (numArg != null) {
          final titleStart = _skipSpaces(text, numArg.$2);
          final titleArg = titleStart < text.length && text[titleStart] == '{'
              ? _balancedArg(text, titleStart)
              : null;
          if (titleArg != null) {
            flushParagraph();
            final numText = numArg.$1.trim();
            final headingText = numText.isEmpty
                ? titleArg.$1
                : 'Chapter $numText: ${titleArg.$1}';
            blocks.add(
              HeadingBlock(
                1,
                _inline(
                  headingText,
                  numText.isEmpty
                      ? map.sublist(
                          titleStart + 1,
                          titleStart + 1 + titleArg.$1.length,
                        )
                      : null,
                ),
                sourceStart: map[i],
              ),
            );
            i = titleArg.$2;
            continue;
          }
        }
      }
      final section = RegExp(
        r'\\((?:sub){0,2})section\*?(?:\s*\[[^\]]*\])?\s*\{',
      ).matchAsPrefix(text, i);
      if (section != null) {
        final arg = _balancedArg(text, section.end - 1);
        if (arg != null) {
          flushParagraph();
          final level = section.group(1)!.length ~/ 3 + 1;
          blocks.add(
            HeadingBlock(
              level,
              _inline(
                arg.$1,
                map.sublist(section.end, section.end + arg.$1.length),
              ),
              sourceStart: map[i],
            ),
          );
          i = arg.$2;
          continue;
        }
      }
      final dpSection = RegExp(
        r'\\(Section|Subsection|Note|exheadin|exhead)(?:\s*\[[^\]]*\])?\s*\{',
      ).matchAsPrefix(text, i);
      if (dpSection != null) {
        final arg = _balancedArg(text, dpSection.end - 1);
        if (arg != null) {
          flushParagraph();
          final level = dpSection.group(1) == 'Section' ? 2 : 3;
          blocks.add(
            HeadingBlock(
              level,
              _inline(
                arg.$1,
                map.sublist(dpSection.end, dpSection.end + arg.$1.length),
              ),
              sourceStart: map[i],
            ),
          );
          i = arg.$2;
          continue;
        }
      }
      final dpExercises = RegExp(
        r'\\Exercises?(?:\s*\[[^\]]*\])?\s*\{',
      ).matchAsPrefix(text, i);
      if (dpExercises != null) {
        final arg = _balancedArg(text, dpExercises.end - 1);
        if (arg != null) {
          flushParagraph();
          final numText = arg.$1.trim();
          blocks.add(
            HeadingBlock(
              2,
              _inline(
                numText.isEmpty ? 'Exercises' : 'Exercises $numText',
                null,
              ),
            ),
          );
          i = arg.$2;
          continue;
        }
      }
      // Euclid's Elements (21076-t.tex) book & proposition macros.
      final mybook = RegExp(r'\\mybook\s*\{').matchAsPrefix(text, i);
      if (mybook != null) {
        final numArg = _balancedArg(text, mybook.end - 1);
        if (numArg != null) {
          final titleStart = _skipSpaces(text, numArg.$2);
          final titleArg = titleStart < text.length && text[titleStart] == '{'
              ? _balancedArg(text, titleStart)
              : null;
          if (titleArg != null) {
            flushParagraph();
            blocks.add(
              HeadingBlock(
                1,
                _inline('Book ${numArg.$1.trim()}: ${titleArg.$1}', null),
              ),
            );
            i = titleArg.$2;
            continue;
          }
        }
      }
      final myprop = RegExp(
        r'\\(mypropflow|mypropflot|mypropl|myprop)(?![a-zA-Z])',
      ).matchAsPrefix(text, i);
      if (myprop != null) {
        final kind = myprop.group(1)!;
        final argCount = switch (kind) {
          'mypropflot' => 6,
          'mypropflow' || 'mypropl' => 5,
          _ => 4,
        };
        var at = myprop.end;
        final args = <(String, int)>[];
        for (var a = 0; a < argCount; a++) {
          at = _skipSpaces(text, at);
          final arg = at < text.length && text[at] == '{'
              ? _balancedArg(text, at)
              : null;
          if (arg == null) break;
          args.add((arg.$1, at + 1));
          at = arg.$2;
        }
        if (args.length == argCount) {
          flushParagraph();
          final propNum = args[1].$1.replaceAll(RegExp(r'\.$'), '').trim();
          final enunciationIdx = switch (kind) {
            'mypropflow' || 'mypropflot' => 4,
            'mypropl' => 3,
            _ => 2,
          };
          final enunciation = args[enunciationIdx];
          final propBlocks = <DocBlock>[
            ...parse(
              enunciation.$1,
              map.sublist(
                enunciation.$2,
                enunciation.$2 + enunciation.$1.length,
              ),
            ),
          ];
          if (kind == 'mypropflot') {
            final post = args[5];
            propBlocks.addAll(
              parse(post.$1, map.sublist(post.$2, post.$2 + post.$1.length)),
            );
          }
          blocks.add(
            TheoremBlock(
              noun: 'Proposition',
              number: propNum.isEmpty ? null : propNum,
              body: propBlocks,
            ),
          );
          i = at;
          continue;
        }
      }
      if (text.startsWith(r'\maketitle', i)) {
        flushParagraph();
        blocks.add(
          TitleBlock(
            title: title?.value,
            author: author?.value,
            date: date?.value,
            titleSourceMap: title?.sourceMap,
            authorSourceMap: author?.sourceMap,
            dateSourceMap: date?.sourceMap,
            titleSpans: title == null
                ? null
                : _inline(title!.value, title!.sourceMap),
            authorSpans: author == null
                ? null
                : _inline(author!.value, author!.sourceMap),
            dateSpans: date == null
                ? null
                : _inline(date!.value, date!.sourceMap),
          ),
        );
        i += r'\maketitle'.length;
        continue;
      }

      writeParagraph(i, text[i]);
      i++;
    }
    flushParagraph();
    return blocks;
  }

  /// Reduces a `tabular` body to its cell grid. Rows split at depth-0
  /// `\\`, cells at depth-0 `&` (depth counts braces and nested
  /// environments, so a nested tabular or a `\text{a \& b}` never splits
  /// the outer grid); rule commands are dropped and `\multicolumn`
  /// becomes a spanning cell.
  TableBlock? _parseTabular(String name, String body) {
    var at = 0;
    // tabular* has a leading {width} argument.
    if (name == 'tabular*') {
      at = _skipSpaces(body, at);
      final width = at < body.length && body[at] == '{'
          ? _balancedArg(body, at)
          : null;
      if (width != null) at = width.$2;
    }
    at = _skipSpaces(body, at);
    if (at < body.length && body[at] == '[') {
      final close = _closeBracket(body, at);
      if (close > 0) at = close + 1;
    }
    at = _skipSpaces(body, at);
    final colspec = at < body.length && body[at] == '{'
        ? _balancedArg(body, at)
        : null;
    if (colspec != null) at = colspec.$2;

    final cellRanges = <List<(int, int)>>[[]];
    var braceDepth = 0;
    var envDepth = 0;
    var cellStart = at;
    var i = at;
    void endCell(int end) => cellRanges.last.add((cellStart, end));
    while (i < body.length) {
      // \verb|...| is verbatim: an & or \\ inside it splits nothing.
      final verb = RegExp(r'\\verb\*?([^a-zA-Z\s])').matchAsPrefix(body, i);
      if (verb != null) {
        final close = body.indexOf(verb.group(1)!, verb.end);
        if (close >= 0 && !body.substring(verb.end, close).contains('\n')) {
          i = close + 1;
          continue;
        }
      }
      if (body[i] == r'\') {
        if (body.startsWith(r'\begin{', i)) {
          envDepth++;
          i += r'\begin{'.length;
          continue;
        }
        if (body.startsWith(r'\end{', i)) {
          if (envDepth > 0) envDepth--;
          i += r'\end{'.length;
          continue;
        }
        if (body.startsWith(r'\\', i) && braceDepth == 0 && envDepth == 0) {
          endCell(i);
          cellRanges.add([]);
          i += 2;
          final length = RegExp(r'\s*\[[^\]\n]*\]').matchAsPrefix(body, i);
          if (length != null) i = length.end;
          cellStart = i;
          continue;
        }
        i += 2;
        continue;
      }
      if (body[i] == '{') {
        braceDepth++;
        i++;
        continue;
      }
      if (body[i] == '}') {
        if (braceDepth > 0) braceDepth--;
        i++;
        continue;
      }
      if (body[i] == '&' && braceDepth == 0 && envDepth == 0) {
        endCell(i);
        cellStart = i + 1;
        i++;
        continue;
      }
      i++;
    }
    endCell(body.length);

    final rules = RegExp(
      r'\\(hline|toprule|midrule|bottomrule|centering|arraybackslash|small|footnotesize|scriptsize)(?![a-zA-Z])'
      r'|\\(cline|hhline|cmidrule|arrayrulecolor|rowcolor|addlinespace)\*?(\([^)]*\))?(\[[^\]]*\])?(\{[^}]*\})?',
    );
    final rows = <List<TableCellData>>[];
    for (final row in cellRanges) {
      final cells = <TableCellData>[];
      var hasContent = false;
      for (final (start, end) in row) {
        var content = body.substring(start, end).replaceAll(rules, ' ').trim();
        var colSpan = 1;
        final multi = RegExp(r'^\\multicolumn\s*').matchAsPrefix(content);
        if (multi != null) {
          var j = multi.end;
          final n = j < content.length && content[j] == '{'
              ? _balancedArg(content, j)
              : null;
          if (n != null) {
            j = _skipSpaces(content, n.$2);
            final spec = j < content.length && content[j] == '{'
                ? _balancedArg(content, j)
                : null;
            if (spec != null) {
              j = _skipSpaces(content, spec.$2);
              final inner = j < content.length && content[j] == '{'
                  ? _balancedArg(content, j)
                  : null;
              if (inner != null) {
                colSpan = int.tryParse(n.$1.trim()) ?? 1;
                content = inner.$1.trim();
              }
            }
          }
        }
        if (content.isNotEmpty) hasContent = true;
        cells.add(
          TableCellData(
            content.isEmpty ? const [] : _inline(content, null),
            colSpan: colSpan < 1 ? 1 : colSpan,
          ),
        );
      }
      if (hasContent) rows.add(cells);
    }
    return rows.isEmpty ? null : TableBlock(rows);
  }
}

/// The depth-0 `\item` marks of a list environment's body: an `\item`
/// inside a nested `\begin{...}...\end{...}` (an inner list, a minipage, a
/// verbatim block) belongs to that inner environment, not this list.
List<RegExpMatch> _topLevelItemMarks(String body) {
  final marks = <RegExpMatch>[];
  var depth = 0;
  final token = RegExp(
    r'\\begin\{[a-zA-Z*]+\}|\\end\{[a-zA-Z*]+\}|\\item(?![a-zA-Z])',
  );
  for (final m in token.allMatches(body)) {
    final matched = m.group(0)!;
    if (matched.startsWith(r'\begin')) {
      depth++;
    } else if (matched.startsWith(r'\end')) {
      if (depth > 0) depth--;
    } else if (depth == 0) {
      marks.add(m);
    }
  }
  return marks;
}

/// Parses inline content: `$...$`, `\(...\)`, `\textbf{}`, `\textit{}`,
/// `\emph{}`, common escapes, and `\\` as a line break.
///
/// When [sourceMap] is given (`sourceMap[i]` = index in the original
/// document of `source[i]`), [InlineMath] spans carry original-source
/// positions; otherwise their spans are null.
List<DocInline> parseInline(
  String source, {
  bool bold = false,
  bool italic = false,
  bool monospace = false,
  bool underline = false,
  Map<String, MacroDefinition> macros = const {},
  Map<String, LabelInfo> labels = const {},
  Map<String, int> citations = const {},
  List<int>? sourceMap,
}) {
  assert(
    sourceMap == null || sourceMap.length == source.length,
    'sourceMap must align 1:1 with source',
  );
  {
    final normalizedDp = _normalizeDpProse(source, sourceMap);
    source = normalizedDp.text;
    sourceMap = normalizedDp.map;
    final expanded = macros.isEmpty
        ? source
        : _expandTextMacros(source, macros);
    // A macro expansion can rewrite text arbitrarily, so per-character
    // source positions no longer line up; math in such a paragraph loses
    // its precise jump-to-source target rather than pointing at the wrong
    // place.
    if (expanded != source) sourceMap = null;
    // Not gated on labels/citations being non-empty: an undefined \ref
    // must still resolve to "??" (matching real LaTeX) rather than leak
    // its raw source, so this always runs when there's a backslash at all
    // (see _resolveReferences). It keeps the source map aligned.
    final resolved = _resolveReferences(expanded, sourceMap, labels, citations);
    source = resolved.text;
    sourceMap = resolved.map;
  }
  final spans = <DocInline>[];
  final run = StringBuffer();

  void flushRun() {
    if (run.isEmpty) return;
    final content = run.toString();
    run.clear();
    // Collapse whitespace runs (LaTeX treats newlines as spaces), and drop
    // the space that would start a line after a forced break.
    var collapsed = content.replaceAll(RegExp(r'\s+'), ' ');
    if (_atLineStart(spans)) collapsed = collapsed.trimLeft();
    if (collapsed.isNotEmpty) {
      spans.add(
        TextRun(
          collapsed,
          bold: bold,
          italic: italic,
          monospace: monospace,
          underline: underline,
        ),
      );
    }
  }

  void addMath(
    String latex,
    int constructStart,
    int constructEnd,
    int delimiterLength,
  ) {
    flushRun();
    final rawMap = sourceMap == null
        ? null
        : _trimmedSlice(
            sourceMap,
            source,
            constructStart + delimiterLength,
            constructEnd - delimiterLength,
          );
    final normalized = _normalizeDpMath(latex, rawMap);
    spans.add(
      InlineMath(
        normalized.latex,
        sourceStart: sourceMap == null ? null : sourceMap[constructStart],
        sourceEnd: sourceMap == null ? null : _spanEnd(sourceMap, constructEnd),
        latexSourceMap: normalized.map,
      ),
    );
  }

  var i = 0;
  while (i < source.length) {
    // Escapes first so \$ never opens math.
    const escapes = {
      r'\$': r'$',
      r'\%': '%',
      r'\&': '&',
      r'\_': '_',
      r'\{': '{',
      r'\}': '}',
      r'\#': '#',
    };
    final escape = escapes.entries
        .where((e) => source.startsWith(e.key, i))
        .firstOrNull;
    if (escape != null) {
      run.write(escape.value);
      i += escape.key.length;
      continue;
    }
    if (source.startsWith(r'\\', i)) {
      flushRun();
      spans.add(const TextRun('\n'));
      i += 2;
      // Swallow the optional length argument of a line break (`\\[2pt]`)
      // instead of rendering "[2pt]" as text.
      final length = RegExp(r'\[[^\]\n]*\]').matchAsPrefix(source, i);
      if (length != null) i = length.end;
      continue;
    }

    // Display math reaching inline context (e.g. inside a list item)
    // degrades to inline math rather than leaking stray dollar signs.
    final doubleDollar = _delimited(source, i, r'$$', r'$$');
    if (doubleDollar != null && doubleDollar.$1.trim().isNotEmpty) {
      addMath(doubleDollar.$1.trim(), i, doubleDollar.$2, 2);
      i = doubleDollar.$2;
      continue;
    }
    final dollar = _delimited(source, i, r'$', r'$');
    if (dollar != null && dollar.$1.trim().isNotEmpty) {
      addMath(dollar.$1.trim(), i, dollar.$2, 1);
      i = dollar.$2;
      continue;
    }
    final paren = _delimited(source, i, r'\(', r'\)');
    if (paren != null && paren.$1.trim().isNotEmpty) {
      addMath(paren.$1.trim(), i, paren.$2, 2);
      i = paren.$2;
      continue;
    }
    // \[...\] display math reaching inline context degrades to inline math
    // too, instead of leaking raw LaTeX.
    final bracket = _delimited(source, i, r'\[', r'\]');
    if (bracket != null && bracket.$1.trim().isNotEmpty) {
      addMath(bracket.$1.trim(), i, bracket.$2, 2);
      i = bracket.$2;
      continue;
    }

    // Two-argument commands: the first argument (URL, color name) isn't
    // shown, so only the second is flushed, recursively parsed and
    // inheriting the current styles.
    const twoArgCommands = {r'\href', r'\textcolor'};
    final twoArgCommand = twoArgCommands
        .where((name) => source.startsWith('$name{', i))
        .firstOrNull;
    if (twoArgCommand != null) {
      final firstEnd = _balancedArg(source, i + twoArgCommand.length)?.$2;
      if (firstEnd != null) {
        final secondStart = _skipSpaces(source, firstEnd);
        final second = _balancedArg(source, secondStart);
        if (second != null) {
          flushRun();
          spans.addAll(
            parseInline(
              second.$1,
              bold: bold,
              italic: italic,
              monospace: monospace,
              underline: underline,
              macros: macros,
              labels: labels,
              citations: citations,
              sourceMap: sourceMap?.sublist(
                secondStart + 1,
                secondStart + 1 + second.$1.length,
              ),
            ),
          );
          i = second.$2;
          continue;
        }
      }
    }
    // TeX accent commands (\'e, \"{u}, \c{c}, ...): approximated with a
    // Unicode combining mark placed after the base letter, which text
    // shaping renders merged with it — simpler and more general than a
    // lookup table of every accent/letter combination, and covers letters
    // this parser has never seen.
    if (source.startsWith(r'\', i)) {
      final marker = i + 1 < source.length ? source[i + 1] : null;
      final symbolMark = marker == null ? null : _accentSymbolMarks[marker];
      final letterMark =
          symbolMark == null &&
              marker != null &&
              i + 2 < source.length &&
              source[i + 2] == '{'
          ? _accentLetterMarks[marker]
          : null;
      final mark = symbolMark ?? letterMark;
      if (mark != null) {
        final based = _accentBase(source, i + 2);
        if (based != null) {
          final content = based.$1;
          // The mark follows the first character, which may be a surrogate
          // pair (`\'{𝑎}`); splitting it would leave unpaired halves.
          final first = String.fromCharCode(content.runes.first);
          run.write(first + mark + content.substring(first.length));
          i = based.$2;
          continue;
        }
        // Declined (e.g. \"{\i}, the dotless-i idiom): keep the whole
        // construct as one literal run — the bare-group handling below
        // must not strip its braces and re-interpret the inside.
        if (i + 2 < source.length && source[i + 2] == '{') {
          final group = _balancedArg(source, i + 2);
          if (group != null) {
            run.write(source.substring(i, group.$2));
            i = group.$2;
            continue;
          }
        }
      }
    }

    // \url and \path's arguments are verbatim (LaTeX doesn't interpret `_`,
    // `%`, etc. inside them), so they're taken as-is rather than
    // recursively parsed.
    const verbatimCommands = {r'\url', r'\path'};
    final verbatimCommand = verbatimCommands
        .where((name) => source.startsWith('$name{', i))
        .firstOrNull;
    if (verbatimCommand != null) {
      final arg = _balancedArg(source, i + verbatimCommand.length);
      if (arg != null) {
        flushRun();
        spans.add(
          TextRun(
            arg.$1,
            bold: bold,
            italic: italic,
            monospace: true,
            underline: underline,
          ),
        );
        i = arg.$2;
        continue;
      }
    }

    // An unescaped ~ is a non-breaking space, not a literal tilde.
    if (source[i] == '~') {
      run.write(' ');
      i++;
      continue;
    }
    // A bare {...} group scopes declarations (`{\ttfamily code}`); recurse
    // so the group's own style switches end at its closing brace and the
    // braces themselves never show.
    if (source[i] == '{') {
      final group = _balancedArg(source, i);
      if (group != null && group.$1.isEmpty) {
        // An empty group is invisible but still a token boundary: after an
        // unexpanded control word (`\to{}b`, see _expandTextMacros) a
        // zero-width space keeps the following letter from reading as part
        // of the control word.
        if (RegExp(r'\\[a-zA-Z]+$').hasMatch(run.toString())) {
          run.write('​');
        }
        i = group.$2;
        continue;
      }
      if (group != null) {
        flushRun();
        spans.addAll(
          parseInline(
            group.$1,
            bold: bold,
            italic: italic,
            monospace: monospace,
            underline: underline,
            macros: macros,
            labels: labels,
            citations: citations,
            sourceMap: sourceMap?.sublist(i + 1, i + 1 + group.$1.length),
          ),
        );
        i = group.$2;
        continue;
      }
    }
    // A stray closing brace (its opener was consumed by an outer construct)
    // prints nothing.
    if (source[i] == '}') {
      i++;
      continue;
    }

    // Control-symbol spacing commands (no letter after the backslash, so
    // the word-boundary logic below doesn't apply to them).
    const controlSymbols = {
      r'\ ': ' ',
      r'\,': ' ',
      r'\;': ' ',
      r'\:': ' ',
      r'\!': '',
      r'\/': '',
      r'\@': '',
    };
    final controlSymbol = controlSymbols.entries
        .where((e) => source.startsWith(e.key, i))
        .firstOrNull;
    if (controlSymbol != null) {
      run.write(controlSymbol.value);
      i += 2;
      continue;
    }

    // Zero-argument symbol commands: replaced with the character they
    // typeset, not a recognized-command lookup, so they need a boundary
    // check (`\ldots` isn't a prefix of some longer, unrelated command).
    const symbolCommands = {
      r'\ldots': '…',
      r'\dots': '…',
      r'\textdagger': '†',
      r'\textddagger': '‡',
      r'\dag': '†',
      r'\ddag': '‡',
      r'\textbar': '|',
      r'\textbackslash': '\\',
      r'\textasciitilde': '~',
      r'\textasciicircum': '^',
      r'\textunderscore': '_',
      r'\textbullet': '•',
      r'\textemdash': '—',
      r'\textendash': '–',
      r'\textquotedblleft': '“',
      r'\textquotedblright': '”',
      r'\textgreater': '>',
      r'\textless': '<',
      r'\S': '§',
      r'\P': '¶',
      r'\copyright': '©',
      r'\textregistered': '®',
      r'\texttrademark': '™',
      r'\LaTeX': 'LaTeX',
      r'\TeX': 'TeX',
      r'\quad': ' ',
      r'\qquad': '  ',
      r'\enspace': ' ',
      r'\thinspace': ' ',
      // \and separates \author/\keywords entries; a middle dot is how
      // multi-author headers commonly typeset it.
      r'\and': ' · ',
      // Classical / Project Gutenberg ligatures and abbreviations.
      r'\ae': 'æ',
      r'\AE': 'Æ',
      r'\oe': 'œ',
      r'\OE': 'Œ',
      r'\ss': 'ß',
      r'\ie': 'i.e. ',
      r'\Ie': 'I.e. ',
      r'\IE': 'i.e. ',
      r'\eg': 'e.g. ',
      r'\cf': 'cf. ',
      r'\NB': 'N.B. ',
      r'\HCF': 'H.C.F.',
      r'\LCM': 'L.C.M.',
      r'\LCD': 'L.C.D.',
      r'\pgram': '▱',
    };
    // \today renders the current date, like a LaTeX compile does.
    if (source.startsWith(r'\today', i) &&
        (i + 6 >= source.length || !_isAsciiLetter(source[i + 6]))) {
      run.write(_todayText());
      i += 6;
      continue;
    }
    // An \and right after a forced line break (`Name \\ \and Name`)
    // already has its line; a separator dot would only start the next one.
    if (source.startsWith(r'\and', i) &&
        (i + 4 >= source.length || !_isAsciiLetter(source[i + 4])) &&
        run.toString().trim().isEmpty &&
        _atLineStart(spans)) {
      i += 4;
      continue;
    }
    final symbol = symbolCommands.entries
        .where(
          (e) =>
              source.startsWith(e.key, i) &&
              (i + e.key.length >= source.length ||
                  !_isAsciiLetter(source[i + e.key.length])),
        )
        .firstOrNull;
    if (symbol != null) {
      run.write(symbol.value);
      i += symbol.key.length;
      continue;
    }

    // \protect is a no-op prefix (it only matters for LaTeX's own fragile/
    // moving-argument machinery), so it's dropped and whatever follows is
    // parsed normally on the next iteration.
    if (source.startsWith(r'\protect', i) &&
        (i + 8 >= source.length || !_isAsciiLetter(source[i + 8]))) {
      i += 8;
      continue;
    }
    // \hfill is horizontal spacing with no visible content of its own.
    if (source.startsWith(r'\hfill', i) &&
        (i + 6 >= source.length || !_isAsciiLetter(source[i + 6]))) {
      i += 6;
      continue;
    }
    // \vspace{...}/\vspace*{...}/\hspace{...} are spacing; their argument
    // is a dimension, not visible content.
    final space = RegExp(r'\\[vh]space\*?').matchAsPrefix(source, i);
    if (space != null) {
      final argStart = space.end;
      final arg = argStart < source.length && source[argStart] == '{'
          ? _balancedArg(source, argStart)
          : null;
      if (arg != null) {
        // \hspace mid-sentence still separates words.
        if (source[i + 1] == 'h') run.write(' ');
        i = arg.$2;
        continue;
      }
    }

    // \verb<delim>...<delim> (and \verb*): verbatim monospace text with an
    // arbitrary one-character delimiter.
    if (source.startsWith(r'\verb', i) &&
        (i + 5 >= source.length || !_isAsciiLetter(source[i + 5]))) {
      var delimAt = i + 5;
      if (delimAt < source.length && source[delimAt] == '*') delimAt++;
      if (delimAt < source.length) {
        final close = source.indexOf(source[delimAt], delimAt + 1);
        if (close > delimAt) {
          flushRun();
          spans.add(
            TextRun(
              source.substring(delimAt + 1, close),
              bold: bold,
              italic: italic,
              monospace: true,
              underline: underline,
            ),
          );
          i = close + 1;
          continue;
        }
      }
    }

    // \symbol{code}: the character with that code ("hex, 'octal, decimal).
    if (source.startsWith(r'\symbol{', i)) {
      final arg = _balancedArg(source, i + 7);
      if (arg != null) {
        final raw = arg.$1.trim();
        final code = raw.startsWith('"')
            ? int.tryParse(raw.substring(1), radix: 16)
            : raw.startsWith("'")
            ? int.tryParse(raw.substring(1), radix: 8)
            : int.tryParse(raw);
        if (code != null && code >= 0 && code <= 0x10FFFF) {
          run.write(String.fromCharCode(code));
          i = arg.$2;
          continue;
        }
      }
    }

    // llncs's \keywords{...}: typeset as a run-in "Keywords:" line, its
    // \and separators becoming middle dots (see symbolCommands).
    if (source.startsWith(r'\keywords{', i)) {
      final arg = _balancedArg(source, i + r'\keywords'.length);
      if (arg != null) {
        flushRun();
        spans.add(const TextRun('\n'));
        spans.add(const TextRun('Keywords: ', bold: true));
        final argStart = i + r'\keywords{'.length;
        spans.addAll(
          parseInline(
            arg.$1,
            bold: bold,
            italic: italic,
            monospace: monospace,
            underline: underline,
            macros: macros,
            labels: labels,
            citations: citations,
            sourceMap: sourceMap?.sublist(argStart, argStart + arg.$1.length),
          ),
        );
        i = arg.$2;
        continue;
      }
    }

    if (source.startsWith(r'\', i)) {
      final word = RegExp(r'[a-zA-Z]+').matchAsPrefix(source, i + 1)?.group(0);
      if (word != null) {
        // \par is a paragraph break reaching inline context: a line break
        // is the closest this model gets.
        if (word == 'par') {
          flushRun();
          spans.add(const TextRun('\n'));
          i += 1 + word.length;
          continue;
        }
        // Scoped declarations (\bfseries, \ttfamily, \scriptsize, ...)
        // style the rest of the enclosing group. Bare-group recursion above
        // already bounds the scope, so applying to the remainder of this
        // source is exactly right.
        const boldDeclarations = {'bfseries', 'bf'};
        const italicDeclarations = {'itshape', 'it', 'em', 'slshape', 'sl'};
        const monospaceDeclarations = {'ttfamily', 'tt'};
        // Size and family switches this renderer doesn't model: scope-level
        // no-ops, far better than leaking the raw command.
        const inertDeclarations = {
          'rmfamily',
          'sffamily',
          'normalfont',
          'upshape',
          'mdseries',
          'scshape',
          'sc',
          'rm',
          'sf',
          'tiny',
          'scriptsize',
          'footnotesize',
          'small',
          'normalsize',
          'large',
          'Large',
          'LARGE',
          'huge',
          'Huge',
          'centering',
          'raggedright',
          'raggedleft',
          'Loosen',
          'loosen',
          'frontmatter',
          'mainmatter',
          'backmatter',
          'FrontMatter',
          'MainMatter',
          'BackMatter',
          'PGBoilerPlate',
          'PGLicense',
          'FlushRunningHeads',
          'PrintBreak',
          'ScreenBreak',
        };
        final styled =
            boldDeclarations.contains(word) ||
            italicDeclarations.contains(word) ||
            monospaceDeclarations.contains(word);
        if (styled || inertDeclarations.contains(word)) {
          final restStart = i + 1 + word.length;
          if (!styled) {
            i = restStart;
            continue;
          }
          flushRun();
          spans.addAll(
            parseInline(
              source.substring(restStart),
              bold: bold || boldDeclarations.contains(word),
              italic: italic || italicDeclarations.contains(word),
              monospace: monospace || monospaceDeclarations.contains(word),
              underline: underline,
              macros: macros,
              labels: labels,
              citations: citations,
              sourceMap: sourceMap?.sublist(restStart),
            ),
          );
          i = source.length;
          continue;
        }
        // Commands that produce nothing visible, with the number of braced
        // arguments to swallow along with them.
        const droppedCommands = {
          'clearpage': 0,
          'cleardoublepage': 0,
          'newpage': 0,
          'pagebreak': 0,
          'nopagebreak': 0,
          'linebreak': 0,
          'break': 0,
          'noindent': 0,
          'indent': 0,
          'ignorespaces': 0,
          'smallskip': 0,
          'medskip': 0,
          'bigskip': 0,
          'sloppy': 0,
          'frenchspacing': 0,
          'relax': 0,
          'leavevmode': 0,
          'strut': 0,
          'vfill': 0,
          'dotfill': 0,
          'hrulefill': 0,
          'tableofcontents': 0,
          'listoffigures': 0,
          'listoftables': 0,
          'printindex': 0,
          'printglossary': 0,
          'printglossaries': 0,
          'makeindex': 0,
          'makeglossaries': 0,
          'appendix': 0,
          'footnotemark': 0,
          'qed': 0,
          'allowdisplaybreaks': 0,
          'onehalfspacing': 0,
          'singlespacing': 0,
          'doublespacing': 0,
          'phantomsection': 0,
          'newblock': 0,
          'tb': 0,
          'Strut': 0,
          'DStrut': 0,
          'Pause': 0,
          'pagestyle': 1,
          'thispagestyle': 1,
          'pagenumbering': 1,
          'linespread': 1,
          'usefont': 4,
          'rowcolors': 3,
          'captionsetup': 1,
          'markright': 1,
          'stepcounter': 1,
          'refstepcounter': 1,
          'enlargethispage': 1,
          'needspace': 1,
          'Needspace': 1,
          'setlength': 2,
          'addtolength': 2,
          'setcounter': 2,
          'addtocounter': 2,
          'numberwithin': 2,
          'markboth': 2,
          'BookMark': 2,
          'pdfbookmark': 2,
          'addcontentsline': 3,
          'bibliographystyle': 1,
          'bibliography': 1,
          'index': 1,
          'glsadd': 1,
          'includegraphics': 1,
          // \thanks is a title-page footnote; this renderer drops it
          // rather than cluttering the centered title block.
          'thanks': 1,
          'phantom': 1,
          'hphantom': 1,
          'vphantom': 1,
          'rule': 2,
        };
        final dropArgs = droppedCommands[word];
        if (dropArgs != null) {
          var j = i + 1 + word.length;
          // An optional [...] group (e.g. \rule[raise]{w}{h}). Commands
          // without arguments take none: `\noindent [0,1]` keeps its
          // interval.
          final jj = _skipSpaces(source, j);
          if (dropArgs > 0 && jj < source.length && source[jj] == '[') {
            final close = _closeBracket(source, jj);
            if (close > 0) j = close + 1;
          }
          var ok = true;
          for (var a = 0; a < dropArgs; a++) {
            final at = _skipSpaces(source, j);
            final arg = _balancedArg(source, at);
            if (arg == null) {
              ok = false;
              break;
            }
            j = arg.$2;
          }
          if (ok) {
            i = j;
            continue;
          }
        }
      }
    }

    const styles = {
      r'\textbf{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\textit{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\emph{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      // \paragraph/\subparagraph are LaTeX's smallest sectioning commands:
      // a bold run-in heading that stays on the same line as the text that
      // follows it, unlike \section and friends, so they belong here rather
      // than alongside HeadingBlock.
      r'\paragraph{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\subparagraph{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Paragraph{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Topic{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Item{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Itemp{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\SubItem{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Example{': (
        bold: true,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Case{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Defn{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Dictum{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Emph{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Title{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Book{': (
        bold: false,
        italic: true,
        monospace: false,
        underline: false,
      ),
      r'\Author{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Ans{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\Par{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\rlap{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\llap{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\texttt{': (
        bold: false,
        italic: false,
        monospace: true,
        underline: false,
      ),
      r'\underline{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: true,
      ),
      // \gls{term}: the glossaries package's inline reference to a term
      // defined elsewhere (\newglossaryentry), which this parser doesn't
      // track. Showing the term itself, unstyled, beats leaking the raw
      // command.
      r'\gls{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      // \textsuperscript{...}: shown at normal size rather than actually
      // raised — this parser's inline model has no notion of baseline
      // offset — but that beats leaking the raw command.
      r'\textsuperscript{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      // Face and family switches, and \mbox's unbreakable box, have no
      // counterpart in this inline model; their text still belongs in the
      // paragraph rather than leaking as a raw command.
      r'\textsc{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\textrm{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\textsf{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\textnormal{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\textup{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
      r'\mbox{': (
        bold: false,
        italic: false,
        monospace: false,
        underline: false,
      ),
    };
    final style = styles.entries
        .where((e) => source.startsWith(e.key, i))
        .firstOrNull;
    if (style != null) {
      final arg = _balancedArg(source, i + style.key.length - 1);
      if (arg != null) {
        flushRun();
        final argStart = i + style.key.length;
        spans.addAll(
          parseInline(
            arg.$1,
            bold: bold || style.value.bold,
            italic: italic || style.value.italic,
            monospace: monospace || style.value.monospace,
            underline: underline || style.value.underline,
            macros: macros,
            labels: labels,
            citations: citations,
            sourceMap: sourceMap?.sublist(argStart, argStart + arg.$1.length),
          ),
        );
        i = arg.$2;
        continue;
      }
    }

    // TeX ligatures: --- em dash, -- en dash, ``/'' curly double quotes,
    // ` a curly opening single quote. Typewriter fonts disable ligatures
    // in TeX, so monospace runs keep their literal characters.
    if (!monospace) {
      if (source.startsWith('---', i)) {
        run.write('—');
        i += 3;
        continue;
      }
      if (source.startsWith('--', i)) {
        run.write('–');
        i += 2;
        continue;
      }
      if (source.startsWith('``', i)) {
        run.write('“');
        i += 2;
        continue;
      }
      if (source.startsWith("''", i)) {
        run.write('”');
        i += 2;
        continue;
      }
      if (source[i] == '`') {
        run.write('‘');
        i++;
        continue;
      }
    }

    run.write(source[i]);
    i++;
  }
  flushRun();
  return spans;
}

/// "July 15, 2026" — what LaTeX's \today typesets on compile day.
String _todayText() {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final now = DateTime.now();
  return '${months[now.month - 1]} ${now.day}, ${now.year}';
}

/// Word and formula counts over parsed [blocks], for the status bar.
({int words, int formulas}) countDocument(List<DocBlock> blocks) {
  var words = 0;
  var formulas = 0;
  final wordRe = RegExp(r'\S+');
  void countSpans(List<DocInline> spans) {
    for (final span in spans) {
      switch (span) {
        case TextRun():
          words += wordRe.allMatches(span.text).length;
        case InlineMath():
          formulas++;
      }
    }
  }

  void countBlocks(List<DocBlock> blocks) {
    for (final block in blocks) {
      switch (block) {
        case TitleBlock():
          block.metadataInlines.forEach(countSpans);
        case HeadingBlock():
          countSpans(block.spans);
        case ParagraphBlock():
          countSpans(block.spans);
        case DisplayMathBlock():
          formulas++;
        case ListBlock():
          block.items.forEach(countBlocks);
        case CodeBlock():
          words += wordRe.allMatches(block.code).length;
        case BibliographyBlock():
          for (final entry in block.entries) {
            countSpans(entry.spans);
          }
        case QuoteBlock():
          countBlocks(block.children);
        case TheoremBlock():
          if (block.title != null) countSpans(block.title!);
          countBlocks(block.body);
        case TableBlock():
          for (final row in block.rows) {
            for (final cell in row) {
              countSpans(cell.spans);
            }
          }
        case CenterBlock():
          countBlocks(block.children);
        case FramedBlock():
          countBlocks(block.children);
        case CaptionBlock():
          countSpans(block.spans);
        case FootnoteBlock():
          countSpans(block.spans);
        case TikzDiagramBlock():
          for (final line in block.diagram.allLabelLines) {
            countSpans(parseInline(line));
          }
        case DiagramBlock():
          break;
      }
    }
  }

  countBlocks(blocks);
  return (words: words, formulas: formulas);
}

/// Original-source index just past the construct whose stripped-text range
/// ends (exclusively) at [exclusiveEnd].
int _spanEnd(List<int> map, int exclusiveEnd) =>
    exclusiveEnd > 0 ? map[exclusiveEnd - 1] + 1 : 0;

/// The slice of [map] covering the *trimmed* content of [text]'s range
/// [start, end): one original-source index per character of
/// `text.substring(start, end).trim()`.
List<int> _trimmedSlice(List<int> map, String text, int start, int end) {
  final raw = text.substring(start, end);
  final leading = raw.length - raw.trimLeft().length;
  final trimmedLength = raw.trim().length;
  return map.sublist(start + leading, start + leading + trimmedLength);
}

/// Index of the `\end{name}` matching the `\begin{name}` whose body starts
/// at [from], skipping over same-name nested environments; -1 when
/// unterminated.
int _matchingEnvEnd(String text, String name, int from) {
  final open = '\\begin{$name}';
  final close = '\\end{$name}';
  var depth = 1;
  var i = from;
  while (i < text.length) {
    if (text.startsWith(close, i)) {
      depth--;
      if (depth == 0) return i;
      i += close.length;
    } else if (text.startsWith(open, i)) {
      depth++;
      i += open.length;
    } else {
      i++;
    }
  }
  return -1;
}

/// Rewrites CRLF/CR line endings as LF, mapping each output character back
/// to its index in [source].
({String text, List<int> map}) _normalizeLineEndings(String source) {
  final out = StringBuffer();
  final map = <int>[];
  var i = 0;
  while (i < source.length) {
    if (source[i] == '\r') {
      out.write('\n');
      map.add(i);
      i += i + 1 < source.length && source[i + 1] == '\n' ? 2 : 1;
    } else {
      out.write(source[i]);
      map.add(i);
      i++;
    }
  }
  return (text: out.toString(), map: map);
}

/// Verbatim-like environments whose body is displayed as code: `%` is a
/// literal character in there, never a comment marker.
final _verbatimEnvironmentRe = RegExp(
  r'\\(begin|end)\{(lstlisting|verbatim|Verbatim|minted|alltt|PGtext)\}',
);

/// Cuts each line at its first unescaped `%` (escaped means preceded by an
/// odd number of backslashes: `\\%` IS a comment, after a line break).
/// A line that was only a comment vanishes entirely, newline included, so
/// it cannot fake the blank line that separates paragraphs (TeX's `%` eats
/// the newline too). Composes the output map from [map], which carries
/// [text]'s characters back to the original source.
///
/// Lines inside a verbatim-like environment (see [_verbatimEnvironmentRe])
/// are kept whole, `%` and all, since a code listing's own comments aren't
/// LaTeX comments.
({String text, List<int> map}) _stripComments(String text, List<int> map) {
  final out = StringBuffer();
  final outMap = <int>[];
  var first = true;
  var joinNextLine = false;
  var inVerbatim = false;
  // Index (in [text]) of the newline terminating the previous kept line;
  // the separator written before the next kept line maps back to it.
  var prevNewline = -1;
  var lineStart = 0;
  while (true) {
    final newlineIdx = text.indexOf('\n', lineStart);
    final lineEnd = newlineIdx >= 0 ? newlineIdx : text.length;
    final line = text.substring(lineStart, lineEnd);
    final lineInVerbatim = inVerbatim;
    final endsVerbatim =
        inVerbatim &&
        _verbatimEnvironmentRe.allMatches(line).any((m) => m.group(1) == 'end');
    var cut = -1;
    if (!inVerbatim || endsVerbatim) {
      // \url/\href/\path read their argument with verbatim-like catcodes in
      // real LaTeX: a % in there (percent-encoded URLs) is a literal
      // character, not a comment. \verb reads up to its delimiter the same
      // way.
      final protected = <(int, int)>[];
      for (final m in RegExp(r'\\(?:url|href|path)\s*\{').allMatches(line)) {
        final arg = _balancedArg(line, m.end - 1);
        if (arg != null) protected.add((m.end, arg.$2));
      }
      for (final m in RegExp(r'\\verb\*?([^a-zA-Z\s])').allMatches(line)) {
        final close = line.indexOf(m.group(1)!, m.end);
        if (close > 0) protected.add((m.end, close));
      }
      for (var i = 0; i < line.length; i++) {
        if (line[i] != '%') continue;
        final at = i;
        if (protected.any((r) => at >= r.$1 && at < r.$2)) continue;
        var backslashes = 0;
        while (i - 1 - backslashes >= 0 && line[i - 1 - backslashes] == r'\') {
          backslashes++;
        }
        if (backslashes.isEven) {
          cut = i;
          break;
        }
      }
    }
    if (endsVerbatim) {
      inVerbatim = false;
    } else if (!inVerbatim) {
      // A marker after the comment cut is commented out. A \begin and \end
      // on one line open and close the environment on that line.
      for (final m in _verbatimEnvironmentRe.allMatches(line)) {
        if (!inVerbatim && cut >= 0 && m.start >= cut) break;
        inVerbatim = m.group(1) == 'begin';
      }
    }
    final stripped = cut < 0 ? line : line.substring(0, cut);
    final commentOnly = cut >= 0 && stripped.trim().isEmpty;
    if (!commentOnly) {
      if (!first && !joinNextLine) {
        out.write('\n');
        outMap.add(map[prevNewline]);
      }
      // TeX skips a line's leading blanks; after a %-ended line nothing
      // else separates the two, so the indentation must not run into the
      // text ("foo%" then "  bar" reads "foobar").
      var skip = 0;
      if (!first && joinNextLine && !lineInVerbatim) {
        while (skip < stripped.length &&
            (stripped[skip] == ' ' || stripped[skip] == '\t')) {
          skip++;
        }
      }
      first = false;
      out.write(stripped.substring(skip));
      for (var k = skip; k < stripped.length; k++) {
        outMap.add(map[lineStart + k]);
      }
      prevNewline = lineEnd;
      joinNextLine = cut >= 0;
    }
    if (newlineIdx < 0) break;
    lineStart = newlineIdx + 1;
  }
  return (text: out.toString(), map: outMap);
}

/// When [text] starts with [open] at [at], returns the content up to the
/// matching [close] and the index just past it.
(String, int)? _delimited(String text, int at, String open, String close) {
  if (!text.startsWith(open, at)) return null;
  final start = at + open.length;
  var i = start;
  while (i < text.length) {
    // Look for the close first (it may itself start with a backslash, e.g.
    // `\]`), then skip escaped characters so `\$` never closes `$...$`.
    if (text.startsWith(close, i)) {
      return (text.substring(start, i), i + close.length);
    }
    i += text[i] == r'\' ? 2 : 1;
  }
  return null;
}

/// Reads a `{...}`-balanced argument starting at the `{` at [at]; returns the
/// content and the index just past the closing `}`.
(String, int)? _balancedArg(String text, int at) {
  if (at >= text.length || text[at] != '{') return null;
  var depth = 0;
  for (var i = at; i < text.length; i++) {
    if (text[i] == r'\') {
      i++; // skip escaped char
      continue;
    }
    if (text[i] == '{') depth++;
    if (text[i] == '}') {
      depth--;
      if (depth == 0) return (text.substring(at + 1, i), i + 1);
    }
  }
  return null;
}

/// Index of the `]` that closes an optional argument, searching from [from]
/// and skipping any `]` inside a brace group (`[{a]b}]`) or escaped with a
/// backslash. Returns -1 when none closes at brace depth 0.
int _closeBracket(String text, int from) {
  var depth = 0;
  for (var i = from; i < text.length; i++) {
    switch (text.codeUnitAt(i)) {
      case 0x5C: // backslash: the next character is literal
        i++;
      case 0x7B:
        depth++;
      case 0x7D:
        if (depth > 0) depth--;
      case 0x5D when depth == 0:
        return i;
    }
  }
  return -1;
}

/// Drops an `\item[label]` optional argument from the start of an item
/// segment, returning the remainder, how many characters were dropped, and
/// the label text itself (null when there was none).
(String, int, String?) _stripItemLabel(String segment) {
  final leading = segment.length - segment.trimLeft().length;
  final trimmed = segment.substring(leading);
  if (!trimmed.startsWith('[')) return (segment, 0, null);
  final close = _closeBracket(trimmed, 0);
  if (close < 0) return (segment, 0, null);
  return (
    trimmed.substring(close + 1),
    leading + close + 1,
    trimmed.substring(1, close),
  );
}

/// First `\command{...}` argument in [text] (whitespace allowed before the
/// brace, and `\command` must not merely prefix a longer command), or null.
({String value, List<int> sourceMap})? _argOf(
  String text,
  List<int> sourceMap,
  String command,
) {
  final match = RegExp(
    '${RegExp.escape(command)}(?![a-zA-Z])\\s*\\{',
  ).firstMatch(text);
  if (match == null) return null;
  final argument = _balancedArg(text, match.end - 1);
  if (argument == null) return null;
  return (
    value: argument.$1,
    sourceMap: sourceMap.sublist(match.end, match.end + argument.$1.length),
  );
}

/// Occurrences of `\newcommand`, `\renewcommand`, `\providecommand`, and the
/// `\def` family that *declare* a macro, as opposed to invoking one.
final _macroDefKeyword = RegExp(
  r'\\(newcommand|renewcommand|providecommand|def|gdef|edef|xdef)(?![a-zA-Z])',
);

/// Collects every user macro declared anywhere in [source] (preamble or
/// body) into one block of `\providecommand`/`\def` statements, in source
/// order.
///
/// RaTeX's macro expander understands `\newcommand` and friends natively,
/// but [parseLatexDocument] hands each formula to RaTeX in isolation, so a
/// formula using a document macro would otherwise produce an
/// "Undefined control sequence" error. Prepending this block to a formula before
/// rendering (see `document_view.dart` and `formula_check.dart`) lets those
/// macros resolve the same way they would in a full LaTeX run.
///
/// `\newcommand`/`\renewcommand` are rewritten to `\providecommand`, which
/// RaTeX accepts whether or not the name is already defined. Left as-is, a
/// `\newcommand` that happens to collide with a RaTeX builtin, or a
/// `\renewcommand` for a name RaTeX never predefined, would throw and take
/// every later formula down with it, since all formulas share one prelude.
String extractMacroPreamble(String source) {
  final normalized = _normalizeLineEndings(source);
  final text = _stripComments(normalized.text, normalized.map).text;

  // Each statement keyed by where it starts, so the two kinds below come
  // out in source order.
  final statements = <(int, String)>[];
  for (final match in _macroDefKeyword.allMatches(text)) {
    final keyword = match.group(1)!;
    final parsed = keyword.endsWith('def')
        ? _parseDefDeclaration(text, match.end)
        : _parseNewcommandDeclaration(text, match.end, rejectDefaultArg: true);
    if (parsed == null) continue;
    final end = keyword.endsWith('def')
        ? _readDefEnd(text, match.end)
        : _readNewcommandEnd(text, match.end);
    if (end == null) continue;
    final rewritten = keyword == 'newcommand' || keyword == 'renewcommand'
        ? r'\providecommand'
        : '\\$keyword';
    statements.add((
      match.start,
      '$rewritten${text.substring(match.end, end)}',
    ));
  }
  // amsmath's \DeclareMathOperator{\name}{text} has no RaTeX counterpart;
  // the macro it defines is \operatorname{text} (starred: with limits).
  for (final match in _declareMathOperator.allMatches(text)) {
    final nameStart = _skipSpaces(text, match.end);
    final nameEnd = _readMacroName(text, nameStart);
    if (nameEnd == null) continue;
    var name = text.substring(nameStart, nameEnd);
    if (name.startsWith('{')) name = name.substring(1, name.length - 1).trim();
    if (!name.startsWith(r'\')) continue;
    final bodyStart = _skipSpaces(text, nameEnd);
    if (bodyStart >= text.length || text[bodyStart] != '{') continue;
    final body = _balancedArg(text, bodyStart);
    if (body == null) continue;
    final operator = match.group(1) == '*'
        ? r'\operatorname*'
        : r'\operatorname';
    statements.add((
      match.start,
      '\\providecommand{$name}{$operator{${body.$1}}}',
    ));
  }
  // \DeclareUrlCommand has no RaTeX counterpart either; inside math its
  // commands only appear in \text{...}, where \texttt is the same look.
  for (final match in _declareUrlCommand.allMatches(text)) {
    final span = _readMacroNameSpan(text, _skipSpaces(text, match.end));
    if (span == null) continue;
    statements.add((
      match.start,
      '\\providecommand{\\${span.$1}}[1]{\\texttt{#1}}',
    ));
  }
  statements.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, statement) in statements) '$statement\n'].join();
}

final _declareMathOperator = RegExp(r'\\DeclareMathOperator(\*?)');

/// Replaces `{\rowcolors[..]{n}{odd}{even}` and the group's closing brace
/// with spaces, so the table the group holds parses as a table. The text
/// keeps its length, so source maps need no change.
String _blankRowcolorGroups(String text) {
  final opener = RegExp(r'\{\s*\\rowcolors(?![a-zA-Z])');
  if (!opener.hasMatch(text)) return text;
  final chars = text.split('');
  for (final match in opener.allMatches(text)) {
    final group = _balancedArg(text, match.start);
    if (group == null) continue;
    var j = _skipSpaces(text, match.end);
    if (j < text.length && text[j] == '[') {
      final close = _closeBracket(text, j);
      if (close < 0) continue;
      j = close + 1;
    }
    var ok = true;
    for (var a = 0; a < 3; a++) {
      final arg = _balancedArg(text, _skipSpaces(text, j));
      if (arg == null) {
        ok = false;
        break;
      }
      j = arg.$2;
    }
    if (!ok || j > group.$2) continue;
    for (var k = match.start; k < j; k++) {
      if (chars[k] != '\n') chars[k] = ' ';
    }
    chars[group.$2 - 1] = ' ';
  }
  return chars.join();
}

/// Index just past a `\newcommand`-family declaration's body, given [from]
/// just after the keyword (`\newcommand`, `\renewcommand`, ...); null when
/// the declaration is too malformed to safely extract.
int? _readNewcommandEnd(String text, int from) {
  var i = _skipSpaces(text, from);
  if (i < text.length && text[i] == '*') i = _skipSpaces(text, i + 1);
  final afterName = _readMacroName(text, i);
  if (afterName == null) return null;
  i = _skipSpaces(text, afterName);
  // Up to two optional `[...]` groups: argument count and a default value
  // for the first argument.
  for (var group = 0; group < 2 && i < text.length && text[i] == '['; group++) {
    final close = _closeBracket(text, i);
    if (close < 0) return null;
    i = _skipSpaces(text, close + 1);
  }
  if (i >= text.length || text[i] != '{') return null;
  return _balancedArg(text, i)?.$2;
}

/// Index just past a `\def`-family declaration's body, given [from] just
/// after the keyword; null when the declaration is too malformed to safely
/// extract.
int? _readDefEnd(String text, int from) {
  final afterName = _readMacroName(
    text,
    _skipSpaces(text, from),
    allowGroup: false,
  );
  if (afterName == null) return null;
  // Parameter text (`#1#2...`, or delimiter tokens) runs up to the body's
  // opening brace; TeX doesn't allow an unescaped `{` inside it.
  var i = afterName;
  while (i < text.length && text[i] != '{') {
    i += text[i] == r'\' ? 2 : 1;
  }
  if (i >= text.length) return null;
  return _balancedArg(text, i)?.$2;
}

/// Consumes the macro name a declaration binds: either a `{...}`-wrapped
/// name (`\newcommand{\foo}`) or a single control sequence
/// (`\newcommand\foo`, always the case for `\def`). Returns the index just
/// past it, or null if [at] isn't the start of either form.
int? _readMacroName(String text, int at, {bool allowGroup = true}) {
  if (allowGroup && at < text.length && text[at] == '{') {
    return _balancedArg(text, at)?.$2;
  }
  if (at >= text.length || text[at] != r'\') return null;
  var i = at + 1;
  if (i < text.length && _isAsciiLetter(text[i])) {
    while (i < text.length && _isAsciiLetter(text[i])) {
      i++;
    }
  } else if (i < text.length) {
    i++; // A single-character control symbol, e.g. `\@`.
  }
  return i;
}

bool _isAsciiLetter(String ch) {
  final code = ch.codeUnitAt(0);
  return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
}

/// Single-symbol TeX accent commands (`\'e`, `\"{u}`, ...), mapped to the
/// Unicode combining mark that reproduces them.
const _accentSymbolMarks = {
  '`': '̀', // grave
  "'": '́', // acute
  '^': '̂', // circumflex
  '"': '̈', // diaeresis/umlaut
  '~': '̃', // tilde
  '=': '̄', // macron
  '.': '̇', // dot above
};

/// Letter-named TeX accent commands (`\c{c}`, `\v{s}`, ...), which (unlike
/// the symbol ones above) always take a braced argument — otherwise `\v`
/// couldn't be told apart from the start of `\vspace`.
const _accentLetterMarks = {
  'c': '̧', // cedilla
  'v': '̌', // caron
  'H': '̋', // double acute
  'k': '̨', // ogonek
  'r': '̊', // ring above
  'd': '̣', // dot below
  'u': '̆', // breve
  'b': '̱', // macron below
};

/// The text an accent command applies to: `{...}`-wrapped (`\"{u}`) or a
/// single bare character (`\"u`). Declining a nested command (`\"{\i}`,
/// LaTeX's dotless-i idiom) leaves the unsupported accent as literal text.
(String, int)? _accentBase(String source, int at) {
  if (at >= source.length) return null;
  if (source[at] == '{') {
    final arg = _balancedArg(source, at);
    if (arg == null || arg.$1.isEmpty || arg.$1.startsWith(r'\')) return null;
    return (arg.$1, arg.$2);
  }
  return _isAsciiLetter(source[at]) ? (source[at], at + 1) : null;
}

int _skipSpaces(String text, int at) {
  var i = at;
  while (i < text.length &&
      (text[i] == ' ' || text[i] == '\t' || text[i] == '\n')) {
    i++;
  }
  return i;
}

/// A parsed `\newcommand`/`\def`-family declaration, kept structured (as
/// opposed to [extractMacroPreamble]'s flat text) so [_expandTextMacros] can
/// substitute `#1`..`#9` itself.
class MacroDefinition {
  const MacroDefinition(this.name, this.argCount, this.body);

  /// Without the leading backslash.
  final String name;
  final int argCount;
  final String body;
}

/// Distributed Proofreaders / Project Gutenberg macros that are handled
/// natively by [_normalizeDpProse], [_normalizeDpMath], [_BlockParser], or
/// [parseInline] so preamble redefinitions (including conditional
/// `\ifthenelse{\boolean{Modernize}}` branches) never clobber source maps or
/// leak raw layout TeX.
const _dpBuiltinMacros = {
  'DPtypo',
  'DPchg',
  'DPmod',
  'DPnote',
  'DPPageSep',
  'Pagelabel',
  'PageLabel',
  'PageSep',
  'ResetCols',
  'First',
  'Inum',
  'Add',
  'Eq',
  'NoSub',
  'DELTA',
  'EPSILON',
  'Tag',
  'lintertext',
  'rintertext',
  'intertext',
  'shortintertext',
  'Chapter',
  'AltChapter',
  'ChapterStar',
  'Section',
  'Subsection',
  'Note',
  'Exercises',
  'Exercise',
  'exhead',
  'exheadin',
  'Paragraph',
  'Topic',
  'Item',
  'Itemp',
  'SubItem',
  'Example',
  'Case',
  'Defn',
  'Dictum',
  'Emph',
  'Title',
  'Book',
  'Author',
  'Ans',
  'Par',
  'Loosen',
  'loosen',
  'tb',
  'Strut',
  'DStrut',
  'Pause',
  'BookMark',
  'mybook',
  'myprop',
  'mypropl',
  'mypropflow',
  'mypropflot',
  'ie',
  'Ie',
  'IE',
  'eg',
  'cf',
  'NB',
  'HCF',
  'LCM',
  'LCD',
  'pgram',
};

final _unportableMacroBodyRe = RegExp(
  r'\\(ifthenelse|boolean|newboolean|setboolean|ifx|ifnum|ifdim|ifmmode|csname|endcsname'
  r'|chapter|section|subsection|subsubsection|paragraph|subparagraph'
  r'|clearpage|cleardoublepage|newpage|pagebreak|nopagebreak|linebreak'
  r'|fancyhead|fancyfoot|thispagestyle|pagestyle|markboth|markright'
  r'|addtocontents|addcontentsline|pdfbookmark|hypertarget|hyperlink'
  r'|settowidth|settoheight|settodepth|setlength|addtolength'
  r'|setcounter|addtocounter|stepcounter|refstepcounter|newcounter'
  r'|newenvironment|renewenvironment|newtheorem'
  r'|makebox|framebox|parbox|raisebox|rule|vspace|hspace|hfill|vfill|dotfill'
  r'|includegraphics|begin|end|item|caption|label|footnote|footnotemark|footnotetext'
  r'|noindent|indent|par|smallskip|medskip|bigskip|enlargethispage|needspace|Needspace)(?![a-zA-Z])',
);

bool _isUnportableMacro(
  String name,
  String body, {
  bool hasDefaultArg = false,
}) {
  if (hasDefaultArg || name.isEmpty) return true;
  if (name.contains('@') || body.contains('@')) return true;
  if (_dpBuiltinMacros.contains(name)) return true;
  return _unportableMacroBodyRe.hasMatch(body);
}

/// Every macro declared anywhere in [text] (already comment-stripped), in
/// source order — later declarations of the same name win, matching how
/// [extractMacroPreamble] normalizes redefinition to `\providecommand`.
Map<String, MacroDefinition> _parseMacroDefs(String text) {
  final defs = <String, MacroDefinition>{};
  for (final match in _macroDefKeyword.allMatches(text)) {
    final keyword = match.group(1)!;
    final def = keyword.endsWith('def')
        ? _parseDefDeclaration(text, match.end)
        : _parseNewcommandDeclaration(text, match.end);
    if (def != null) defs[def.name] = def;
  }
  // url's \DeclareUrlCommand\name{...} defines \name{arg} as \url{arg}
  // in its own style: typeset it as \url, verbatim and monospace.
  for (final name in _urlCommandNames(text)) {
    defs[name] = MacroDefinition(name, 1, r'\url{#1}');
  }
  return defs;
}

final _declareUrlCommand = RegExp(r'\\DeclareUrlCommand(?![a-zA-Z])');

/// The names (without the backslash) that `\DeclareUrlCommand` defines.
List<String> _urlCommandNames(String text) => [
  for (final match in _declareUrlCommand.allMatches(text))
    if (_readMacroNameSpan(text, _skipSpaces(text, match.end)) case (
      final name,
      _,
    ))
      name,
];

MacroDefinition? _parseNewcommandDeclaration(
  String text,
  int from, {
  bool rejectDefaultArg = false,
}) {
  var i = _skipSpaces(text, from);
  if (i < text.length && text[i] == '*') i = _skipSpaces(text, i + 1);
  final name = _readMacroNameSpan(text, i);
  if (name == null) return null;
  i = _skipSpaces(text, name.$2);
  var argCount = 0;
  var hasDefaultArg = false;
  for (var group = 0; group < 2 && i < text.length && text[i] == '['; group++) {
    final close = _closeBracket(text, i);
    if (close < 0) return null;
    if (group == 0) {
      argCount = int.tryParse(text.substring(i + 1, close).trim()) ?? 0;
    } else {
      hasDefaultArg = true;
    }
    i = _skipSpaces(text, close + 1);
  }
  if (i >= text.length || text[i] != '{') return null;
  final body = _balancedArg(text, i);
  if (body == null) return null;
  if (_isUnportableMacro(
    name.$1,
    body.$1,
    hasDefaultArg: rejectDefaultArg && hasDefaultArg,
  )) {
    return null;
  }
  return MacroDefinition(name.$1, argCount, body.$1);
}

MacroDefinition? _parseDefDeclaration(String text, int from) {
  final name = _readMacroNameSpan(
    text,
    _skipSpaces(text, from),
    allowGroup: false,
  );
  if (name == null) return null;
  var i = name.$2;
  var argCount = 0;
  while (i < text.length && text[i] != '{') {
    if (text[i] == '#') argCount++;
    i += text[i] == r'\' ? 2 : 1;
  }
  if (i >= text.length) return null;
  final body = _balancedArg(text, i);
  if (body == null || _isUnportableMacro(name.$1, body.$1)) return null;
  return MacroDefinition(name.$1, argCount, body.$1);
}

/// Like [_readMacroName], but also returns the name itself (without its
/// leading backslash).
(String, int)? _readMacroNameSpan(
  String text,
  int at, {
  bool allowGroup = true,
}) {
  if (allowGroup && at < text.length && text[at] == '{') {
    final arg = _balancedArg(text, at);
    if (arg == null) return null;
    final raw = arg.$1.trim();
    return (raw.startsWith(r'\') ? raw.substring(1) : raw, arg.$2);
  }
  final end = _readMacroName(text, at, allowGroup: false);
  return end == null ? null : (text.substring(at + 1, end), end);
}

/// Expands custom macros in plain prose text — [extractMacroPreamble]
/// covers macros used *inside* math (RaTeX's own expander handles those
/// natively), but text outside of math needs its own, simpler pass: a
/// paper's own shorthand (`\fn{name}`, `\ghlink{path}{text}`, and the like)
/// is common in real-world LaTeX and would otherwise show up as raw source.
///
/// This is not a full TeX macro engine: no delimited
/// parameters, no conditionals, no expansion inside an argument before it's
/// substituted. Bounded recursion (macros expanding to other macros) keeps
/// a definition cycle from looping forever.
String _expandTextMacros(
  String text,
  Map<String, MacroDefinition> macros, [
  int depth = 0,
]) {
  if (macros.isEmpty || depth > 8 || !text.contains(r'\')) return text;
  final out = StringBuffer();
  var i = 0;
  var changed = false;
  // True immediately after writing an unexpanded control word (`\foo`, left
  // as-is because it isn't one of [macros]) or a macro expansion whose body
  // itself ends in one. Naive string concatenation loses TeX's token
  // boundaries: real TeX keeps a macro's expansion as tokens distinct from
  // whatever preceded it, but re-lexing the concatenated *text* would merge
  // a following letter into that control word (`\to` + an expansion of "b"
  // reads back as the single, undefined control word `\tob`). An empty
  // group after the control word blocks that merge without changing what
  // it means.
  var afterBareControlWord = false;
  while (i < text.length) {
    if (text[i] != r'\') {
      out.write(text[i]);
      afterBareControlWord = false;
      i++;
      continue;
    }
    final name = RegExp(r'[a-zA-Z]+').matchAsPrefix(text, i + 1)?.group(0);
    final macro = name == null ? null : macros[name];
    if (macro == null) {
      // Not a declared macro (a control symbol like `\%`, or a real
      // KaTeX/RaTeX command): copy the whole control word verbatim.
      final end = name == null ? i + 1 : i + 1 + name.length;
      out.write(text.substring(i, end));
      afterBareControlWord = name != null;
      i = end;
      continue;
    }
    var j = i + 1 + name!.length;
    final args = <String>[];
    for (var a = 0; a < macro.argCount; a++) {
      j = _skipSpaces(text, j);
      final arg = j < text.length && text[j] == '{'
          ? _balancedArg(text, j)
          : null;
      if (arg == null) break;
      args.add(arg.$1);
      j = arg.$2;
    }
    if (args.length != macro.argCount) {
      // A required argument is missing (e.g. `\foo` used with no braces
      // where `\foo` needs one): leave the name as literal text rather
      // than guessing.
      out.write(r'\');
      out.write(name);
      afterBareControlWord = true;
      i += 1 + name.length;
      continue;
    }
    // A single pass over the original body, substituting #1..#9 from
    // [args]: sequential replaceAll calls would risk re-matching a "#N"
    // that an earlier substitution's own argument value happened to
    // contain.
    final body = macro.body.replaceAllMapped(RegExp(r'#([1-9])'), (m) {
      final index = int.parse(m.group(1)!) - 1;
      return index < args.length ? args[index] : m.group(0)!;
    });
    if (afterBareControlWord && body.isNotEmpty && _isAsciiLetter(body[0])) {
      out.write('{}');
    }
    out.write(body);
    afterBareControlWord = RegExp(r'\\[a-zA-Z]+$').hasMatch(body);
    i = j;
    changed = true;
  }
  final result = out.toString();
  return changed ? _expandTextMacros(result, macros, depth + 1) : result;
}

/// [latex] with the Distributed Proofreaders / Project Gutenberg macros of the
/// shared compat table (and the other DP math conventions) normalized, as
/// formulas are before they reach ratex.
String normalizeCompatMath(String latex) => _normalizeDpMath(latex, null).latex;

/// [text] with the prose and editorial DP macros normalized, as paragraph
/// text is before it is parsed.
String normalizeCompatProse(String text) => _normalizeDpProse(text, null).text;

/// One piece of an expanded compat macro: literal text, or the argument
/// source span `[start, end)` that is normalized and kept.
typedef _CompatPiece = ({String? literal, int start, int end});

/// Expands [macro], whose control word ends at [wordEnd] in [source], into
/// pieces, so callers can keep their source maps 1:1 (the literal text maps to
/// the command, the arguments to themselves). Null when its arguments are not
/// all braced groups, in which case the text is left for ratex's own macro.
({int end, List<_CompatPiece> pieces})? _expandCompatMacro(
  CompatMacro macro,
  String source,
  int wordEnd,
) {
  final rename = macro.rename;
  if (macro.arity == 0 || rename != null) {
    return (
      end: wordEnd,
      pieces: [(literal: rename ?? macro.template, start: 0, end: 0)],
    );
  }
  var at = wordEnd;
  if (macro.optional) {
    at = _skipSpaces(source, at);
    if (at < source.length && source[at] == '[') {
      final close = _closeBracket(source, at);
      if (close > at) at = close + 1;
    }
  }
  final args = <(int, int)>[];
  for (var k = 0; k < macro.arity; k++) {
    at = _skipSpaces(source, at);
    final arg = at < source.length && source[at] == '{'
        ? _balancedArg(source, at)
        : null;
    if (arg == null) return null;
    args.add((at + 1, at + 1 + arg.$1.length));
    at = arg.$2;
  }
  final pieces = <_CompatPiece>[];
  final literal = StringBuffer();
  void flush() {
    if (literal.isEmpty) return;
    pieces.add((literal: literal.toString(), start: 0, end: 0));
    literal.clear();
  }

  final template = macro.template;
  for (var k = 0; k < template.length; k++) {
    final digit = template[k] == '#' && k + 1 < template.length
        ? int.tryParse(template[k + 1])
        : null;
    if (digit != null && digit >= 1 && digit <= macro.arity) {
      flush();
      final (start, end) = args[digit - 1];
      pieces.add((literal: null, start: start, end: end));
      k++;
    } else {
      literal.write(template[k]);
    }
  }
  flush();
  return (end: at, pieces: pieces);
}

/// Normalizes Project Gutenberg / Distributed Proofreaders editorial,
/// drop-cap, and page-marker commands in prose (and embedded inline math)
/// while keeping [map] 1:1 aligned with [source] so formula source spans stay
/// exact.
({String text, List<int>? map}) _normalizeDpProse(
  String source,
  List<int>? map,
) {
  if (!source.contains(r'\')) return (text: source, map: map);
  final out = StringBuffer();
  final outMap = map == null ? null : <int>[];

  void writeSynthetic(String replacement, int sourceIndex) {
    out.write(replacement);
    if (outMap != null && map != null) {
      for (var k = 0; k < replacement.length; k++) {
        outMap.add(map[sourceIndex]);
      }
    }
  }

  void copyRange(int start, int end) {
    out.write(source.substring(start, end));
    if (outMap != null && map != null) {
      for (var k = start; k < end; k++) {
        outMap.add(map[k]);
      }
    }
  }

  void appendNormalized(String slice, List<int>? sliceMap) {
    final norm = _normalizeDpProse(slice, sliceMap);
    out.write(norm.text);
    if (outMap != null && norm.map != null) {
      outMap.addAll(norm.map!);
    }
  }

  var i = 0;
  while (i < source.length) {
    if (source[i] != r'\') {
      out.write(source[i]);
      outMap?.add(map![i]);
      i++;
      continue;
    }
    if (i + 1 < source.length && !_isAsciiLetter(source[i + 1])) {
      copyRange(i, i + 2);
      i += 2;
      continue;
    }
    final word = RegExp(r'[a-zA-Z]+').matchAsPrefix(source, i + 1)?.group(0);
    if (word == null) {
      out.write(source[i]);
      outMap?.add(map![i]);
      i++;
      continue;
    }
    final wordEnd = i + 1 + word.length;
    final cmdSource = i;

    // Distributed Proofreaders / Project Gutenberg macros from the shared
    // compat_macros.json table (editorial markup, \First, \efrac, \ds, ...).
    final compat = compatMacros[word];
    if (compat != null && compat.category != 'math') {
      final expansion = _expandCompatMacro(compat, source, wordEnd);
      if (expansion != null) {
        for (final piece in expansion.pieces) {
          final literal = piece.literal;
          if (literal != null) {
            writeSynthetic(literal, cmdSource);
          } else {
            appendNormalized(
              source.substring(piece.start, piece.end),
              map?.sublist(piece.start, piece.end),
            );
          }
        }
        i = expansion.end;
        continue;
      }
    }

    // DP style commands that accept an optional [short] argument before {text}:
    // strip the [short] group so parseInline's styles table matches \Cmd{text}.
    if (const {
      'Paragraph',
      'Topic',
      'Item',
      'Itemp',
      'SubItem',
      'Example',
      'Case',
      'Defn',
      'Dictum',
      'Emph',
    }.contains(word)) {
      final optAt = _skipSpaces(source, wordEnd);
      if (optAt < source.length && source[optAt] == '[') {
        final close = _closeBracket(source, optAt);
        if (close > optAt) {
          final braceAt = _skipSpaces(source, close + 1);
          if (braceAt < source.length && source[braceAt] == '{') {
            copyRange(i, wordEnd);
            i = braceAt;
            continue;
          }
        }
      }
    }

    // Wrapper macros that are not in the shared table: \Eq{X}, \NoSub{X} -> X.
    if (const {'Eq', 'NoSub'}.contains(word)) {
      var at = _skipSpaces(source, wordEnd);
      if (at < source.length && source[at] == '[') {
        final close = _closeBracket(source, at);
        if (close > at) at = _skipSpaces(source, close + 1);
      }
      final arg = at < source.length && source[at] == '{'
          ? _balancedArg(source, at)
          : null;
      if (arg != null) {
        final sliceStart = at + 1;
        appendNormalized(
          arg.$1,
          map?.sublist(sliceStart, sliceStart + arg.$1.length),
        );
        i = arg.$2;
        continue;
      }
    }

    copyRange(i, wordEnd);
    i = wordEnd;
  }

  return (text: out.toString(), map: outMap);
}

/// Normalizes Project Gutenberg / Distributed Proofreaders math conventions
/// inside inline and display formulas while preserving [map] 1:1 with [latex]:
/// * the macros of the shared `compat_macros.json` table (see
///   `compat_macros.g.dart`): `\DPtypo{orig}{corr}` -> `corr`, `\efrac` ->
///   `\frac`, `\ds` -> `\displaystyle`, `\DPnote{...}` -> ``, ...
/// * `\Eq{X}`, `\NoSub{X}`, `\rlap{X}`, `\llap{X}` -> `X`
/// * `\Par{X}` -> `(X)`
/// * `\lintertext{...}`, `\rintertext{...}`, `\intertext{...}`,
///   `\shortintertext{...}`, `\Tag{...}`, and `\displaybreak[...]`
({String latex, List<int>? map}) _normalizeDpMath(
  String latex,
  List<int>? map,
) {
  assert(
    map == null || map.length == latex.length,
    'map must align 1:1 with latex',
  );
  if (!latex.contains(r'\')) return (latex: latex, map: map);

  final out = StringBuffer();
  final outMap = map == null ? null : <int>[];

  void writeSynthetic(String replacement, int sourceIndex) {
    out.write(replacement);
    if (outMap != null) {
      for (var k = 0; k < replacement.length; k++) {
        outMap.add(sourceIndex);
      }
    }
  }

  void copyRange(int start, int end) {
    out.write(latex.substring(start, end));
    if (outMap != null && map != null) {
      for (var k = start; k < end; k++) {
        outMap.add(map[k]);
      }
    }
  }

  void appendNormalized(String slice, List<int>? sliceMap) {
    final norm = _normalizeDpMath(slice, sliceMap);
    out.write(norm.latex);
    if (outMap != null && norm.map != null) {
      outMap.addAll(norm.map!);
    }
  }

  // Emits a \text{...} run for \intertext/\lintertext/\rintertext/\Tag,
  // splitting any embedded $...$ math back out of \text{...} so RaTeX never
  // sees a '$' inside text mode.
  void emitIntertextRun(
    String content,
    List<int>? contentMap,
    int openSource,
    int closeSource,
  ) {
    final normalized = _normalizeDpMath(content, contentMap);
    final text = normalized.latex;
    final textMap = normalized.map;
    writeSynthetic(r'\text{', openSource);
    var inMath = false;
    var k = 0;
    while (k < text.length) {
      if (text[k] == r'\' && k + 1 < text.length && text[k + 1] == r'$') {
        out.write(r'\$');
        if (outMap != null && textMap != null) {
          outMap
            ..add(textMap[k])
            ..add(textMap[k + 1]);
        }
        k += 2;
        continue;
      }
      if (text[k] == r'$') {
        final src = textMap == null ? openSource : textMap[k];
        if (!inMath) {
          writeSynthetic('}', src);
          inMath = true;
        } else {
          writeSynthetic(r'\text{', src);
          inMath = false;
        }
        k++;
        continue;
      }
      out.write(text[k]);
      if (outMap != null && textMap != null) {
        outMap.add(textMap[k]);
      }
      k++;
    }
    if (!inMath) {
      writeSynthetic('}', closeSource);
    }
  }

  var i = 0;
  while (i < latex.length) {
    if (latex[i] != r'\') {
      out.write(latex[i]);
      outMap?.add(map![i]);
      i++;
      continue;
    }
    if (i + 1 < latex.length && !_isAsciiLetter(latex[i + 1])) {
      copyRange(i, i + 2);
      i += 2;
      continue;
    }
    final word = RegExp(r'[a-zA-Z]+').matchAsPrefix(latex, i + 1)?.group(0);
    if (word == null) {
      out.write(latex[i]);
      outMap?.add(map![i]);
      i++;
      continue;
    }
    final wordEnd = i + 1 + word.length;
    final cmdSource = map == null ? 0 : map[i];

    // Distributed Proofreaders / Project Gutenberg macros from the shared
    // compat_macros.json table (editorial markup, \First, \efrac, \ds, ...).
    final compat = compatMacros[word];
    if (compat != null) {
      final expansion = _expandCompatMacro(compat, latex, wordEnd);
      if (expansion != null) {
        for (final piece in expansion.pieces) {
          final literal = piece.literal;
          if (literal != null) {
            writeSynthetic(literal, cmdSource);
          } else {
            appendNormalized(
              latex.substring(piece.start, piece.end),
              map?.sublist(piece.start, piece.end),
            );
          }
        }
        i = expansion.end;
        continue;
      }
    }

    // Single-argument wrapper macros that are not in the shared table:
    // \Eq{X}, \NoSub{X}, \rlap{X}, \llap{X}, \clap{X}, \smash{X} -> X.
    if (const {'Eq', 'NoSub', 'rlap', 'llap', 'clap', 'smash'}.contains(word)) {
      var at = _skipSpaces(latex, wordEnd);
      if (at < latex.length && latex[at] == '[') {
        final close = _closeBracket(latex, at);
        if (close > at) at = _skipSpaces(latex, close + 1);
      }
      final arg = at < latex.length && latex[at] == '{'
          ? _balancedArg(latex, at)
          : null;
      if (arg != null) {
        final sliceStart = at + 1;
        appendNormalized(
          arg.$1,
          map?.sublist(sliceStart, sliceStart + arg.$1.length),
        );
        i = arg.$2;
        continue;
      }
    }

    // Wentworth's \Par{X} -> (X).
    if (word == 'Par') {
      final at = _skipSpaces(latex, wordEnd);
      final arg = at < latex.length && latex[at] == '{'
          ? _balancedArg(latex, at)
          : null;
      if (arg != null) {
        final sliceStart = at + 1;
        writeSynthetic('(', cmdSource);
        appendNormalized(
          arg.$1,
          map?.sublist(sliceStart, sliceStart + arg.$1.length),
        );
        writeSynthetic(')', map == null ? 0 : map[arg.$2 - 1]);
        i = arg.$2;
        continue;
      }
    }

    // Zero-output math spacing/break hints (with optional [...] group).
    if (const {
      'displaybreak',
      'allowdisplaybreaks',
      'Pause',
      'Strut',
      'DStrut',
      'tb',
      'noindent',
      'indent',
    }.contains(word)) {
      var at = wordEnd;
      final optAt = _skipSpaces(latex, at);
      if (optAt < latex.length && latex[optAt] == '[') {
        final close = _closeBracket(latex, optAt);
        if (close > optAt) at = close + 1;
      }
      if (word == 'noindent' || word == 'indent') {
        at = _skipSpaces(latex, at);
      }
      i = at;
      continue;
    }

    // Intertext and equation-tag commands in DPalign* / DPgather* / align*.
    if (const {
      'lintertext',
      'rintertext',
      'intertext',
      'shortintertext',
      'Tag',
    }.contains(word)) {
      var at = wordEnd;
      if (at < latex.length && latex[at] == '*') at++;
      at = _skipSpaces(latex, at);
      if (at < latex.length && latex[at] == '[') {
        final close = _closeBracket(latex, at);
        if (close > at) at = _skipSpaces(latex, close + 1);
      }
      final arg = at < latex.length && latex[at] == '{'
          ? _balancedArg(latex, at)
          : null;
      if (arg != null) {
        final sliceStart = at + 1;
        final closeSource = map == null ? 0 : map[arg.$2 - 1];
        if (word == 'lintertext') {
          emitIntertextRun(
            arg.$1,
            map?.sublist(sliceStart, sliceStart + arg.$1.length),
            cmdSource,
            closeSource,
          );
          writeSynthetic(r'\quad ', closeSource);
        } else if (word == 'rintertext' || word == 'Tag') {
          writeSynthetic(r'\quad', cmdSource);
          emitIntertextRun(
            arg.$1,
            map?.sublist(sliceStart, sliceStart + arg.$1.length),
            cmdSource,
            closeSource,
          );
        } else {
          final preceding = out.toString().trimRight();
          if (preceding.isNotEmpty && !preceding.endsWith(r'\\')) {
            writeSynthetic(r'\\ ', cmdSource);
          }
          emitIntertextRun(
            arg.$1,
            map?.sublist(sliceStart, sliceStart + arg.$1.length),
            cmdSource,
            closeSource,
          );
          writeSynthetic(r' \\', closeSource);
        }
        i = arg.$2;
        continue;
      }
    }

    copyRange(i, wordEnd);
    i = wordEnd;
  }

  return (latex: out.toString(), map: outMap);
}

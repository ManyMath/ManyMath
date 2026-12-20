// Prints the stored settings the showcase screenshots start from: four
// invented documents, the bundled sample papers marked as removed, the theme
// and the document to open. tool/capture_showcase.sh writes the output into
// the desktop app's shared_preferences.json or the browser's localStorage.
//
//   dart run tool/showcase_seed.dart --format linux|web --theme light \
//       --open lecture [--split 0.42]
//
// The documents are written for the screenshots: no real people, courses or
// data.
import 'dart:convert';
import 'dart:io';

import 'package:manymath/src/papers.dart';

const _lecture = r'''
\documentclass{article}
\usepackage{amsmath,amsthm}
\newtheorem{theorem}{Theorem}
\newtheorem{definition}{Definition}
\newcommand{\R}{\mathbb{R}}

\title{Lecture 4: Continuity}
\author{Real Analysis, autumn term}
\date{Week 4}

\begin{document}
\maketitle

\section{Continuity at a point}

\begin{definition}
A function $f \colon \R \to \R$ is continuous at
$a$ if for every $\varepsilon > 0$ there is a
$\delta > 0$ such that
\[
  |x - a| < \delta \implies
  |f(x) - f(a)| < \varepsilon .
\]
\end{definition}

Polynomials, $\sin$, $\cos$ and $e^x$ are
continuous everywhere, and so are sums, products
and compositions of continuous functions.

\section{Sequences}

\begin{theorem}
$f$ is continuous at $a$ exactly when
$f(x_n) \to f(a)$ for every sequence $x_n \to a$.
\end{theorem}

This turns questions about $\varepsilon$ and
$\delta$ into questions about limits of
sequences, which are often easier to check.

\section{The intermediate value theorem}

\begin{theorem}
If $f$ is continuous on $[a, b]$ and
$f(a) < y < f(b)$, then $f(c) = y$ for some
$c \in (a, b)$.
\end{theorem}

\begin{proof}
Let $c = \sup \{ x \in [a, b] : f(x) < y \}$.
Continuity rules out both $f(c) < y$ and
$f(c) > y$, so $f(c) = y$.
\end{proof}

\section{Uniform continuity}

$f$ is uniformly continuous on $I$ if one
$\delta$ works for every point:
\begin{equation}
  \forall \varepsilon > 0 \; \exists \delta > 0 \;
  \forall x, y \in I :
  |x - y| < \delta \implies
  |f(x) - f(y)| < \varepsilon .
\end{equation}

\subsection{An example}

On $(0, 1]$ the function $f(x) = 1/x$ is
continuous but not uniformly continuous: the
points $x_n = 1/n$ get closer while $f(x_n)$
moves apart.

\section{Exercises}

\begin{enumerate}
  \item Show that $f(x) = x^2$ is uniformly
    continuous on $[0, 1]$.
  \item Prove that $x^5 - 3x + 1$ has a root in
    $(0, 1)$.
  \item Find a function continuous at exactly
    one point.
\end{enumerate}
\end{document}
''';

const _problemSet = r'''
\documentclass{article}
\usepackage{amsmath}

\title{Problem Set 3}
\author{Calculus II}
\date{Due Monday}

\begin{document}
\maketitle

\section{Problems}

\begin{enumerate}
  \item Evaluate
    $\displaystyle \int_0^{\pi} x \sin x \, dx$.
  \item Find the area between $y = x^2$ and
    $y = 2x$.
  \item Decide whether
    $\sum_{n=1}^{\infty} \frac{n}{2^n}$
    converges.
\end{enumerate}

\section{Solutions}

\textbf{Problem 1.} Integrate by parts with
$u = x$ and
$dv = \sin x \, dx$:
\begin{align}
  \int_0^{\pi} x \sin x \, dx
    &= \Big[ -x \cos x \Big]_0^{\pi}
      + \int_0^{\pi} \cos x \, dx \\
    &= \pi + \Big[ \sin x \Big]_0^{\pi} = \pi .
\end{align}

\textbf{Problem 2.} The curves meet at $x = 0$
and $x = 2$, so
\[
  A = \int_0^2 (2x - x^2) \, dx
    = \left[ x^2 - \frac{x^3}{3} \right]_0^2
    = \frac{4}{3} .
\]

\textbf{Problem 3.} By the ratio test,
\[
  \lim_{n \to \infty}
    \frac{(n + 1) / 2^{n + 1}}{n / 2^n}
    = \frac{1}{2} < 1 ,
\]
so the series converges. Its sum is $2$.
\end{document}
''';

const _linearAlgebra = r'''
\documentclass{article}
\usepackage{amsmath}

\title{Linear Algebra Summary}
\author{Study group notes}
\date{}

\begin{document}
\maketitle

\section{Eigenvalues}

The eigenvalues of $A$ are the roots of
$\det(A - \lambda I) = 0$. For
\[
  A = \begin{pmatrix}
    2 & 1 \\ 1 & 2
  \end{pmatrix},
  \qquad
  \det(A - \lambda I) = (2 - \lambda)^2 - 1 ,
\]
so $\lambda = 1$ and $\lambda = 3$, with
eigenvectors $(1, -1)$ and $(1, 1)$.

\section{Diagonalization}

If $A$ has $n$ independent eigenvectors, then
$A = P D P^{-1}$ and
\[
  A^k = P D^k P^{-1} =
  P \begin{pmatrix}
    1 & 0 \\ 0 & 3^k
  \end{pmatrix} P^{-1} .
\]

\section{Facts to remember}

\begin{tabular}{ll}
  Trace & the sum of the eigenvalues \\
  Determinant & the product of the eigenvalues \\
  Symmetric $A$ & real, orthogonal eigenvectors \\
\end{tabular}
\end{document}
''';

const _abstract = r'''
\documentclass{article}
\usepackage{amsmath}

\title{Seminar Abstract}
\author{Graduate seminar}
\date{}

\begin{document}
\maketitle

\section{Counting lattice paths}

The number of paths from $(0, 0)$ to $(m, n)$
that take unit steps right or up is
$\binom{m + n}{n}$. Paths that never rise above
the diagonal are counted by the Catalan numbers,
\[
  C_n = \frac{1}{n + 1} \binom{2n}{n}
      = 1, 1, 2, 5, 14, 42, \ldots
\]
We will see three proofs and a few surprising
places these numbers turn up.
\end{document}
''';

/// The documents, newest first, with how long ago each was edited.
const _documents = <(String, String, String, Duration)>[
  ('lecture', 'Lecture 4: Continuity', _lecture, Duration(minutes: 12)),
  ('problems', 'Problem set 3', _problemSet, Duration(hours: 5)),
  ('algebra', 'Linear algebra summary', _linearAlgebra, Duration(days: 2)),
  ('abstract', 'Seminar abstract', _abstract, Duration(days: 9)),
];

void main(List<String> args) {
  String option(String name, String fallback) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final format = option('format', 'linux');
  final now = DateTime.now();
  final settings = <String, Object>{
    'manymath.documents.v1': jsonEncode(<Object>[
      for (final (id, name, source, age) in _documents)
        <String, Object>{
          'id': id,
          'name': name,
          'source': source.trimLeft(),
          'updatedAt': now.subtract(age).millisecondsSinceEpoch,
        },
    ]),
    // The bundled papers are real; leave them out of the screenshots.
    'manymath.settings.removedSeeds': jsonEncode(<String>[
      for (final paper in papers) paper.key,
    ]),
    'manymath.settings.lastOpen': option('open', 'lecture'),
    'manymath.settings.appTheme': option('theme', 'light'),
    'manymath.settings.split': double.parse(option('split', '0.5')),
  };
  // shared_preferences prefixes every key with "flutter."; on the web each
  // value is stored as JSON text.
  final out = <String, Object>{
    for (final MapEntry(:key, :value) in settings.entries)
      'flutter.$key': format == 'web' ? jsonEncode(value) : value,
  };
  stdout.write(jsonEncode(out));
}

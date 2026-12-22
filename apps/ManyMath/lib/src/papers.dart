import 'papers/carrot_core_audit.dart';
import 'papers/fcmpp_function_analysis.dart';
import 'papers/fcmpp_implementation_audit.dart';
import 'papers/frostlass_code_audit.dart';
import 'papers/frostlass_thresholdization.dart';
import 'papers/rage_audit.dart';
import 'papers/rage_guide.dart';
import 'papers/tclsag_implementation_review.dart';
import 'papers/zk_battleship.dart';

/// A real-world LaTeX paper bundled with ManyMath, used to seed a fresh
/// document store so the editor and the RaTeX engine are exercised against
/// complex, hand-written formatting rather than only the toy templates in
/// `templates.dart`.
class PaperDocument {
  const PaperDocument({
    required this.key,
    required this.name,
    required this.source,
  });

  /// The paper's full title, which it was first bundled under. Stored seed
  /// documents and removed papers are recorded by it, so it never changes.
  final String key;

  /// The short title the document list shows.
  final String name;
  final String source;
}

/// The papers in `papers/` at the repository root, each reduced to its
/// root `.tex` file (none of them `\input` or `\include` another file).
const papers = <PaperDocument>[
  PaperDocument(
    key:
        'FROSTLASS: Flexible Ring-Oriented Schnorr-like Thresholdized '
        'Linkably Anonymous Signature Scheme',
    name: 'FROSTLASS signature scheme',
    source: frostlassThresholdizationSource,
  ),
  PaperDocument(
    key: 'Serai Monero Networks Audit',
    name: 'Serai Monero networks audit',
    source: frostlassCodeAuditSource,
  ),
  PaperDocument(
    key: 'A Cryptographic and Implementation Review of Rage',
    name: 'Rage security review',
    source: rageAuditSource,
  ),
  PaperDocument(key: 'Rage Guide', name: 'Rage guide', source: rageGuideSource),
  PaperDocument(
    key: 'CARROT carrot_core Implementation Audit',
    name: 'CARROT carrot_core audit',
    source: carrotCoreAuditSource,
  ),
  PaperDocument(
    key: 'T-CLSAG Implementation Security Audit',
    name: 'Salvium T-CLSAG audit',
    source: tclsagImplementationReviewSource,
  ),
  PaperDocument(
    key: 'FCMP++ Function Analysis',
    name: 'FCMP++ function analysis',
    source: fcmppFunctionAnalysisSource,
  ),
  PaperDocument(
    key: 'FCMP++ Crosswalk: Audit Locator Key',
    name: 'FCMP++ crosswalk',
    source: fcmppImplementationAuditSource,
  ),
  PaperDocument(
    key: 'Zero-Knowledge Battleship Without Smart Contracts',
    name: 'Zero-knowledge Battleship',
    source: zkBattleshipSource,
  ),
];

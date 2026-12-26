/// The fonts bundled with the app, and which of them each role offers.
///
/// Three roles keep monospace where alignment matters and nowhere else: text
/// (entries and headings), interface (the bar, labels, lists), and figures
/// (numbers). Every font is under the SIL Open Font License; tool/build_fonts.dart
/// fetches them and writes assets/fonts/.
library;

enum FontRole { text, interface, figures }

class BundledFont {
  const BundledFont(this.family, this.package, {this.italic = true});

  /// The name shown in Settings and registered with Flutter.
  final String family;

  /// The Fontsource package on npm: `@fontsource/<package>`.
  final String package;

  /// Whether the italic style is bundled too (figures fonts need none).
  final bool italic;

  /// The family holding characters beyond basic Latin (Polish, Czech, Turkish…),
  /// used as a fallback so every font stays small.
  String get extendedFamily => '$family Ext';
}

const bundledFonts = [
  BundledFont('IM Fell Great Primer', 'im-fell-great-primer'),
  BundledFont('Newsreader', 'newsreader'),
  BundledFont('EB Garamond', 'eb-garamond'),
  BundledFont('Literata', 'literata'),
  BundledFont('Source Serif 4', 'source-serif-4'),
  BundledFont('iA Writer Quattro', 'ia-writer-quattro'),
  BundledFont('Atkinson Hyperlegible Next', 'atkinson-hyperlegible-next'),
  BundledFont('IBM Plex Sans', 'ibm-plex-sans'),
  BundledFont('Instrument Sans', 'instrument-sans'),
  BundledFont('Monaspace Xenon', 'monaspace-xenon', italic: false),
  BundledFont('Monaspace Argon', 'monaspace-argon', italic: false),
  BundledFont('IBM Plex Mono', 'ibm-plex-mono', italic: false),
  BundledFont('iA Writer Mono', 'ia-writer-mono', italic: false),
];

/// The curated choices for each role, default first. Fonts you add to the
/// fonts folder are offered for every role after these.
const fontChoices = <FontRole, List<String>>{
  FontRole.text: [
    'IM Fell Great Primer',
    'Newsreader',
    'EB Garamond',
    'Literata',
    'Source Serif 4',
    'iA Writer Quattro',
    'Atkinson Hyperlegible Next',
  ],
  FontRole.interface: [
    'Newsreader',
    'IBM Plex Sans',
    'Atkinson Hyperlegible Next',
    'iA Writer Quattro',
    'Instrument Sans',
  ],
  FontRole.figures: ['Monaspace Xenon', 'Monaspace Argon', 'IBM Plex Mono', 'iA Writer Mono'],
};

BundledFont? bundledFont(String family) {
  for (final font in bundledFonts) {
    if (font.family == family) return font;
  }
  return null;
}

/// The families to try for characters [family] lacks.
List<String> extendedFamilies(String family) => [?bundledFont(family)?.extendedFamily];

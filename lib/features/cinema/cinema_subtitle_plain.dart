/// SRT and VTT files also contain ASS overrides after a mux or format
/// conversion. Only remove a brace group starting with a subtitle command;
/// dialogue such as "{译者注}" and "{a,b}" is not a control sequence.
final _override = RegExp(r'\{[ \t]*\\+([^{}\r\n]+)\}');
final _command = RegExp(
  r'^(?:fn|r(?:$|\\|[A-Z\u0080-\uFFFF])|'
  r'(?:pos|move|org|fad|fade|i?clip|t)\s*\(|'
  r'(?:an|a|b|be|blur|i|u|s|[xy]?(?:bord|shad)|fe|fs|fsc[xy]|fsp|'
  r'fr[xyz]?|fa[xy]|[1-4]?[ac]|alpha|k[oft]?|q|p|pbo)(?=$|[\\&+\-.\d \t]))',
  caseSensitive: false,
);
final _drawing = RegExp(r'\\p(\d+)(?=[\\ \t}]|$)', caseSensitive: false);
final _extraLine = RegExp(r'\n[ \t]*\n+');

String cinemaPlainSubtitleText(String text, {bool ass = false}) {
  if (!text.contains(r'\')) return text.trim();
  var drawing = false;
  var cursor = 0;
  final clean = StringBuffer();
  for (final group in _override.allMatches(text)) {
    if (!_command.hasMatch(group[1]!)) continue;
    if (!drawing) clean.write(text.substring(cursor, group.start));
    for (final mode in _drawing.allMatches(group[0]!)) {
      drawing = (int.tryParse(mode[1]!) ?? 0) > 0;
    }
    cursor = group.end;
  }
  if (!drawing) clean.write(text.substring(cursor));
  var result = clean.toString().replaceAll(r'\N', '\n');
  if (ass || cursor > 0) {
    result = result.replaceAll(r'\n', '\n').replaceAll(r'\h', ' ');
  }
  // Blank lines delimit cues in SRT. A styling-only line must not split
  // the Chinese and English parts of a single time range on round trip.
  return result.replaceAll(_extraLine, '\n').trim();
}

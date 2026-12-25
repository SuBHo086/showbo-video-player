import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart' hide Text;

import '../store/app_store.dart';
import 'translations.dart';

/// The language the app shows; set by the app from [S.language] before it draws.
Language appLanguage = Language.english;

/// A widget for names that come from the user's files: never translated.
typedef Name = m.Text;

/// The texts with a gap ("{} videos"), the most specific first.
final _patterns = [
  for (final k in translations.keys.where((k) => k.contains('{}')).toList()..sort((a, b) => b.length - a.length))
    (RegExp('^${k.split('{}').map(RegExp.escape).join('(.*?)')}\$', dotAll: true), translations[k]!),
];
final _done = <(Language, String), String>{};

/// [s] in the app's language, or as it is where there is no translation.
String tr(String s) {
  if (appLanguage == Language.english) return s;
  if (_done.length > 2000) _done.clear(); // texts with a running time in them
  return _done[(appLanguage, s)] ??= _translate(s);
}

String _pick((String, String) t) => appLanguage == Language.bengali ? t.$1 : t.$2;

String _translate(String s) {
  if (translations[s] case final t?) return _pick(t);
  for (final (pattern, t) in _patterns) {
    final hit = pattern.firstMatch(s);
    if (hit == null) continue;
    final parts = [for (var i = 1; i <= hit.groupCount; i++) translations[hit[i]] == null ? hit[i]! : _pick(translations[hit[i]]!)];
    var next = 0;
    return _pick(t).replaceAllMapped(RegExp(r'\{(\d?)\}'), (g) => parts[g[1]!.isEmpty ? next++ : int.parse(g[1]!) - 1]);
  }
  return s;
}

/// Flutter's [m.Text], shown in the app's language. The code keeps the English text, so searching and tests work on that.
class Text extends StatelessWidget {
  const Text(this.data, {super.key, this.style, this.textAlign, this.maxLines, this.overflow, this.softWrap, this.textScaler});
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final TextScaler? textScaler;

  @override
  Widget build(BuildContext context) {
    Localizations.maybeLocaleOf(context); // drawn again when the language changes
    // Letter spacing breaks the line that joins Bengali and Hindi letters.
    final look = appLanguage == Language.english ? style : (style ?? const TextStyle()).copyWith(letterSpacing: 0);
    return m.Text(tr(data), style: look, textAlign: textAlign, maxLines: maxLines, overflow: overflow, softWrap: softWrap, textScaler: textScaler);
  }
}

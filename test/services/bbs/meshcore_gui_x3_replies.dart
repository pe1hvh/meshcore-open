// X3 session replies (meshcore-gui 1.28.0), written by hand after the
// protocol section §3 of the assignment: the board of
// meshcore_gui_replies.dart, newest record first. The header is a
// TXT_TYPE_PLAIN DM; every data part is a TXT_TYPE_CLI_DATA DM of at most
// 160 UTF-8 bytes holding whole lines, and only a record longer than one
// part goes on with `+` lines in the next part(s).

import 'dart:convert';

const String x3Epoch = '1794395431';

const String x3Retention = 'R|*:90,A:0,U:90,S:30,ME:90,MI:90';

const String x3LongText =
    'Lange melding met accenten é ü ø en emoji 📡 Lange melding met accenten '
    'é ü ø en emoji 📡 Lange melding met accenten é ü ø en emoji 📡 Lange '
    'melding met accenten é ü ø en emoji 📡 Lange melding met accenten é ü ø '
    'en emoji 📡 Lange melding met accenten é ü ø en emoji 📡';

/// The records of the board, newest first; message 2 was deleted.
final List<String> x3Records = [
  '13|4102445880|S||PE1HVH|${'x' * 135} woord',
  for (var id = 12; id >= 7; id--)
    '$id|${4102445520 + (id - 7) * 60}|MI||PE1HVH|Vermist bericht $id',
  '6|4102445100|S||PE1HVH|$x3LongText',
  '5|4102445040|OLD||PE1HVH|Bericht in vervallen categorie',
  '4|4102444980|ME||PE1HVH|Regel 1 Regel 2',
  '3|4102444920|S||PD/0XYZ|Repeater Hattem a|b weer online',
  '1|4102444800|U|Zwolle|PE1HVH|Dijk Zwolle-Zuid lekt bij gemaal',
];

/// The header of a session: `X3|tag|epoch|parts|n|more|del_seq|top_id|`
/// `since_id|since_del|upto|dict`.
String x3Header(
  String tag, {
  required int parts,
  required int count,
  bool more = false,
  int deletionSeq = 1,
  required int topId,
  int sinceId = 0,
  int sinceDeletion = 0,
  int upto = 0,
  String epoch = x3Epoch,
}) =>
    'X3|$tag|$epoch|$parts|$count|${more ? 1 : 0}|$deletionSeq|$topId|'
    '$sinceId|$sinceDeletion|$upto|0';

/// The data parts of session [tag] for [lines] (already in session order:
/// `R|`, `-`, records newest first), each `<tag>|<index>|P<lines>`.
List<String> x3Parts(String tag, List<String> lines, {int maxBytes = 160}) {
  final parts = <String>[];
  var body = '';
  int bytes(String text) => utf8.encode(text).length;
  String prefix(int index) => '$tag|$index|P';
  int room() => maxBytes - bytes(prefix(parts.length + 1));
  void flush() {
    if (body.isEmpty) return;
    parts.add('${prefix(parts.length + 1)}$body');
    body = '';
  }

  for (final line in lines) {
    final whole = '$line\n';
    if (bytes(body + whole) <= room()) {
      body += whole;
      continue;
    }
    flush();
    if (bytes(whole) <= room()) {
      body = whole;
      continue;
    }
    // Longer than one part: cut on a character, go on with `+` lines.
    final id = line.substring(0, line.indexOf('|'));
    var rest = line;
    var first = true;
    while (rest.isNotEmpty) {
      final lead = first ? '' : '+$id|';
      var cut = '';
      for (final rune in rest.runes) {
        final next = cut + String.fromCharCode(rune);
        if (bytes('$lead$next\n') > room()) break;
        cut = next;
      }
      body = '$lead$cut\n';
      rest = rest.substring(cut.length);
      first = false;
      if (rest.isNotEmpty) flush();
    }
  }
  flush();
  return parts;
}

/// Lines of a whole session of [records] (newest first).
List<String> x3Lines(List<String> records, {bool deletions = true}) => [
  x3Retention,
  if (deletions) '-2',
  ...records,
];

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/models/bbs_board.dart';
import 'package:meshcore_open/services/bbs/bbs_protocol.dart';

import 'meshcore_gui_compressed_replies.dart';
import 'meshcore_gui_replies.dart';
import 'meshcore_gui_x3_replies.dart';

String joined(List<String> dms) => dms.join('\n');

final epoch = guiSync00.first.split('|')[1];

const categories = [
  BbsCategory('A', 'ADDRESSES'),
  BbsCategory('U', 'URGENT'),
  BbsCategory('S', 'STATUS'),
  BbsCategory('ME', 'MEDICAL'),
  BbsCategory('MI', 'MISSING'),
];

const longText =
    'Lange melding met accenten é ü ø en emoji 📡 Lange melding met accenten '
    'é ü ø en emoji 📡 Lange melding met accenten é ü ø en emoji 📡 Lange '
    'melding met accenten é ü ø en emoji 📡 Lange melding met accenten é ü ø '
    'en emoji 📡 Lange melding met accenten é ü ø en emoji 📡';

void main() {
  group('commands', () {
    test('build the DM texts', () {
      expect(BbsProtocol.helpCommand, '!h x');
      expect(BbsProtocol.syncCommand(12, 3), '!x 12 3');
      expect(BbsProtocol.postCommand('U', 'Dijk lekt'), '!p U Dijk lekt');
    });
  });

  group('parseHelp', () {
    test('reads the abbreviation table in board order', () {
      expect(BbsProtocol.parseHelp(joined(guiHelp)), categories);
    });

    test('accepts category names with spaces', () {
      expect(BbsProtocol.parseHelp('BBS\n!p ...\nA=ALL CALLS U=URGENT'), const [
        BbsCategory('A', 'ALL CALLS'),
        BbsCategory('U', 'URGENT'),
      ]);
    });

    test('a board without categories gives an empty list', () {
      expect(BbsProtocol.parseHelp('BBS\n!p ...'), isEmpty);
      expect(BbsProtocol.parseHelp('BBS\n!p ...\nRegions: Zwolle'), isEmpty);
    });

    test('other text is not a help reply', () {
      expect(BbsProtocol.parseHelp('Hallo'), isNull);
      expect(BbsProtocol.parseHelp(''), isNull);
    });
  });

  group('parseHelpSettings', () {
    const help =
        'BBS\n!p [cat] [text] | !r [cat] [1-5] | !s [cat] [query]\n'
        'X|a=4,f=1,w=45,k=1.5\nU=URGENT S=STATUS';

    test('reads the delivery settings line of !h x', () {
      expect(
        BbsProtocol.parseHelpSettings(help),
        const BbsDeliverySettings(
          attempts: 4,
          floodAfter: 1,
          floodMinWait: Duration(seconds: 45),
          waitFactor: 1.5,
          announced: true,
        ),
      );
    });

    test('the categories are read past the settings line', () {
      expect(BbsProtocol.parseHelp(help), const [
        BbsCategory('U', 'URGENT'),
        BbsCategory('S', 'STATUS'),
      ]);
      expect(
        BbsProtocol.parseHelp('BBS\n!p ...\nX|a=3,f=2,w=30,k=1.2'),
        isEmpty,
      );
    });

    test('unknown keys are ignored, invalid values keep their default', () {
      expect(
        BbsProtocol.parseHelpSettings('BBS\nX|a=0,f=1.5,w=x,k=0.5,z=9,q'),
        const BbsDeliverySettings(announced: true),
      );
      expect(
        BbsProtocol.parseHelpSettings('BBS\nX|w=12.5'),
        const BbsDeliverySettings(
          floodMinWait: Duration(milliseconds: 12500),
          announced: true,
        ),
      );
    });

    test('a help text without the line gives null', () {
      expect(BbsProtocol.parseHelpSettings(joined(guiHelp)), isNull);
    });
  });

  group('parsePostedId', () {
    test('reads the id from the confirmation', () {
      expect(BbsProtocol.parsePostedId(joined(guiPost)), 14);
      expect(BbsProtocol.parsePostedId('Unknown category'), isNull);
    });
  });

  group('parseSync', () {
    test('first reply: header, retention, records and deletions', () {
      final reply = BbsProtocol.parseSync(joined(guiSync00))!;
      expect(reply.epoch, epoch);
      expect(reply.count, 10);
      expect(reply.more, isTrue);
      expect(reply.deletionSeq, 1);
      expect(reply.deletionCount, 1);
      expect(reply.lineCount, 14);
      expect(reply.receivedLines, 14);
      expect(reply.retention, {
        '*': 90,
        'A': 0,
        'U': 90,
        'S': 30,
        'ME': 90,
        'MI': 90,
      });
      expect(reply.records.map((r) => r.id), [1, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
      expect(reply.deletedIds, [2]);
      expect(reply.isComplete, isTrue);

      final first = reply.records.first;
      expect(first.timestamp, 4102444800);
      expect(first.category, 'U');
      expect(first.region, 'Zwolle');
      expect(first.sender, 'PE1HVH');
      expect(first.text, 'Dijk Zwolle-Zuid lekt bij gemaal');
    });

    test('text keeps its | and the sender has it replaced', () {
      final record = BbsProtocol.parseSync(
        joined(guiSync00),
      )!.records.firstWhere((r) => r.id == 3);
      expect(record.sender, 'PD/0XYZ');
      expect(record.text, 'Repeater Hattem a|b weer online');
    });

    test('line breaks arrive as spaces', () {
      final record = BbsProtocol.parseSync(
        joined(guiSync00),
      )!.records.firstWhere((r) => r.id == 4);
      expect(record.text, 'Regel 1 Regel 2');
    });

    test('continuation lines across DMs restore multi-byte text', () {
      final record = BbsProtocol.parseSync(
        joined(guiSync00),
      )!.records.firstWhere((r) => r.id == 6);
      expect(record.text, longText);
    });

    test('a removed category arrives with its full name', () {
      final reply = BbsProtocol.parseSync(joined(guiSync00))!;
      final board = BbsBoard(categories: categories);
      final messages = reply.messagesFor(board);
      expect(messages.firstWhere((m) => m.id == 5).category, 'OLD');
      expect(messages.firstWhere((m) => m.id == 1).category, 'URGENT');
      expect(messages.firstWhere((m) => m.id == 7).category, 'MISSING');
    });

    test('follow-up and empty replies', () {
      final next = BbsProtocol.parseSync(joined(guiSync100))!;
      expect(next.more, isFalse);
      expect(next.records.map((r) => r.id), [11, 12, 13]);
      expect(next.isComplete, isTrue);

      final empty = BbsProtocol.parseSync(joined(guiSync131))!;
      expect(empty.count, 0);
      expect(empty.records, isEmpty);
      expect(empty.deletedIds, isEmpty);
      expect(empty.isComplete, isTrue);
    });

    test('a space at the cut of a long record is kept', () {
      final record = BbsProtocol.parseSync(
        joined(guiSync100),
      )!.records.firstWhere((r) => r.id == 13);
      expect(record.text, '${'x' * 135} woord');
    });

    test('a reply cut short leaves out its last record', () {
      final reply = BbsProtocol.parseSync(guiSync00.take(2).join('\n'))!;
      expect(reply.receivedLines, 5);
      expect(reply.isComplete, isFalse);
      expect(reply.records.map((r) => r.id), [1, 3, 4]);
    });

    test('a reply cut inside continuation lines leaves out that record', () {
      final reply = BbsProtocol.parseSync(guiSync00.take(4).join('\n'))!;
      expect(reply.isComplete, isFalse);
      expect(reply.records.map((r) => r.id), [1, 3, 4, 5]);
    });

    test('a reply cut after its records keeps them all', () {
      final reply = BbsProtocol.parseSync(
        'X1|1|1|0|9|9|4\nR|*:90\n1|1000|U||PE1HVH|Dijk lekt\n-3,4,5',
      )!;
      expect(reply.isComplete, isFalse);
      expect(reply.records.map((r) => r.id), [1]);
      expect(reply.deletedIds, [3, 4, 5]);
    });

    test('a reply cut after the first part of a record leaves it out', () {
      final reply = BbsProtocol.parseSync(guiSync100.take(2).join('\n'))!;
      expect(reply.isComplete, isFalse);
      expect(reply.records.map((r) => r.id), [11, 12]);
    });

    test('the usage line is not a sync reply', () {
      expect(BbsProtocol.parseSync(joined(guiUsage)), isNull);
    });

    test('malformed replies throw', () {
      expect(() => BbsProtocol.parseSync('X1|1|0|0|0'), throwsFormatException);
      expect(
        () => BbsProtocol.parseSync('X1|1|0|0|0|0'),
        throwsFormatException,
      );
      expect(
        () => BbsProtocol.parseSync('X1|1|1|0|0|0|1\n+5|orphan'),
        throwsFormatException,
      );
      expect(
        () => BbsProtocol.parseSync('X1|1|1|0|0|0|1\n5|1|U|'),
        throwsFormatException,
      );
      expect(
        () => BbsProtocol.parseSync('X1|1|1|0|0|0|1\nhallo'),
        throwsFormatException,
      );
      expect(
        () => BbsProtocol.parseSync('X1|1|0|0|0|0|0\nR|*:90'),
        throwsFormatException,
      );
    });
  });

  group('BbsBoard.retentionDaysFor', () {
    const board = BbsBoard(
      categories: categories,
      retention: {'*': 60, 'A': 0, 'S': 30},
    );

    test('uses the category, then *, then 90 days', () {
      expect(board.retentionDaysFor('ADDRESSES'), 0);
      expect(board.retentionDaysFor('STATUS'), 30);
      expect(board.retentionDaysFor('URGENT'), 60);
      expect(board.retentionDaysFor('OLD'), 60);
      expect(
        const BbsBoard(categories: categories).retentionDaysFor('URGENT'),
        BbsBoard.defaultRetentionDays,
      );
    });
  });

  group('compressed replies (meshcore-gui 1.26.4)', () {
    test('the flag follows both numbers', () {
      expect(BbsProtocol.syncCommand(12, 3, compressed: true), '!x 12 3 z');
    });

    test('inflated, a compressed reply is the X1 reply with an X2 header', () {
      final inner = BbsProtocol.inflateSync(joined(guiZ00))!;
      final plain = joined(guiSync00).split('\n');
      final lines = inner.split('\n');
      expect(lines.first, '${plain.first.replaceFirst('X1|', 'X2|')}|0|0');
      final reply = BbsProtocol.parseSync(inner)!;
      final x1 = BbsProtocol.parseSync(joined(guiSync00))!;
      expect(reply.isComplete, isTrue);
      expect(reply.requestSinceId, 0);
      expect(reply.requestSinceDeletion, 0);
      expect(x1.requestSinceId, isNull);
      expect(
        reply.records.map((r) => (r.id, r.text)),
        x1.records.map((r) => (r.id, r.text)),
      );
      expect(reply.deletedIds, x1.deletedIds);
    });

    test('the first parts give only whole lines', () {
      final full = BbsProtocol.inflateSync(joined(guiZ00))!;
      for (var k = 1; k < guiZ00.length; k++) {
        final part = BbsProtocol.inflateSync(joined(guiZ00.take(k).toList()))!;
        expect(full.startsWith(part), isTrue);
        final reply = BbsProtocol.parseSync(part);
        if (reply != null) expect(reply.isComplete, isFalse);
      }
    });

    test('a damaged reply is a FormatException', () {
      expect(
        () => BbsProtocol.inflateSync('${BbsProtocol.compressedTag}ab#d'),
        throwsFormatException,
      );
    });

    test('plain text is not a compressed reply', () {
      expect(BbsProtocol.inflateSync(joined(guiSync00)), isNull);
    });
  });

  group('looksLikeSyncData', () {
    test('recognises parts of sync and help replies', () {
      for (final dm in [...guiSync00, guiSync40[3], guiZ00.first]) {
        expect(BbsProtocol.looksLikeSyncData(dm), isTrue, reason: dm);
      }
      for (final dm in guiZ00.skip(1)) {
        expect(BbsProtocol.looksLikeSyncData(dm), isFalse, reason: dm);
        expect(
          BbsProtocol.looksLikeSyncData(dm, compressed: true),
          isTrue,
          reason: dm,
        );
      }
      expect(BbsProtocol.looksLikeSyncData(guiHelp.first), isFalse);
      expect(BbsProtocol.looksLikeSyncData(guiHelp.first, help: true), isTrue);
    });

    test('ordinary messages are not sync data', () {
      for (final dm in [
        'Hallo van de operator',
        'Test',
        '',
        'ok?',
        // A !r reply, which a user may ask for in the chat.
        '2026-11-18 12:30 PE1HVH [URGENT] Dijk lekt\n'
            '2026-11-18 12:31 PE1OUM [STATUS] ok',
        'Zelfstandigenaftrek',
      ]) {
        expect(BbsProtocol.looksLikeSyncData(dm), isFalse, reason: dm);
      }
    });
  });

  group('X3', () {
    Map<int, String> payloads(List<String> parts, {Set<int> skip = const {}}) {
      final result = <int, String>{};
      for (final text in parts) {
        final part = BbsProtocol.parseX3Part(text)!;
        if (!skip.contains(part.index)) result[part.index] = part.payload;
      }
      return result;
    }

    final parts = x3Parts('Ab', x3Lines(x3Records));

    test('commands: !xs without z, !xr with ranges', () {
      expect(BbsProtocol.sessionCommand(0, 0, 0), '!xs 0 0 0');
      expect(BbsProtocol.sessionCommand(13, 1, 9), '!xs 13 1 9');
      expect(BbsProtocol.encodeIndexes([14, 3, 12, 7, 13]), '3,7,12-14');
      expect(BbsProtocol.encodeIndexes([1, 2]), '1,2');
      expect(BbsProtocol.decodeIndexes('3,7,12-14'), [3, 7, 12, 13, 14]);
      expect(BbsProtocol.repairCommand('Ab', [2, 5, 6, 7]), '!xr Ab 2,5-7');
      expect(BbsProtocol.repairCommand('Ab', const []), isNull);
    });

    test('a !xr list that does not fit one DM keeps the lowest indexes', () {
      final missing = [for (var i = 1; i <= 400; i += 2) i];
      final command = BbsProtocol.repairCommand('Ab', missing)!;
      expect(utf8.encode(command).length, lessThanOrEqualTo(160));
      final listed = BbsProtocol.decodeIndexes(command.split(' ').last);
      expect(listed, missing.take(listed.length).toList());
      expect(listed.length, lessThan(missing.length));
    });

    test('every data part fits one DM', () {
      expect(parts, hasLength(8));
      for (final part in parts) {
        expect(utf8.encode(part).length, lessThanOrEqualTo(160), reason: part);
      }
    });

    test('header, gone and part are parsed', () {
      final header = BbsProtocol.parseX3Header(
        x3Header('Ab', parts: 8, count: 12, topId: 13, upto: 9, more: true),
      )!;
      expect(header.tag, 'Ab');
      expect(header.epoch, x3Epoch);
      expect(header.parts, 8);
      expect(header.count, 12);
      expect(header.more, isTrue);
      expect(header.deletionSeq, 1);
      expect(header.topId, 13);
      expect(header.upto, 9);
      expect(BbsProtocol.parseX3Header('X3|Ab|gone'), isNull);
      expect(BbsProtocol.parseX3Header('X1|1|2'), isNull);
      expect(
        () => BbsProtocol.parseX3Header('X3|Ab|1|2'),
        throwsFormatException,
      );
      expect(BbsProtocol.parseX3Gone('X3|Ab|gone'), 'Ab');
      expect(BbsProtocol.parseX3Gone('X3|Ab|1|8'), isNull);

      final part = BbsProtocol.parseX3Part(parts.first)!;
      expect(part.tag, 'Ab');
      expect(part.index, 1);
      expect(part.flag, 'P');
      expect(part.payload, '$x3Retention\n-2\n');
      expect(BbsProtocol.parseX3Part('Ab|3|Zxyz')!.flag, 'Z');
      expect(BbsProtocol.parseX3Part('Ab|0|Px'), isNull);
      expect(BbsProtocol.parseX3Part('Hallo daar'), isNull);
      expect(BbsProtocol.looksLikeSyncData('X3|Ab|gone'), isTrue);
    });

    test('a whole session gives every record, newest first', () {
      final content = BbsProtocol.assembleX3(payloads(parts), parts.length);
      expect(content.records.map((r) => r.id), [
        13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 1, //
      ]);
      expect(content.records.first.text, '${'x' * 135} woord');
      expect(content.records[7].text, x3LongText);
      expect(content.deletedIds, [2]);
      expect(content.retention['A'], 0);
      expect(content.retentionComplete, isTrue);
      expect(content.run, 8);
      expect(content.lowestInRun, 1);
    });

    test('a missing part leaves out only what it holds', () {
      // Part 6 holds the middle of record 6.
      final content = BbsProtocol.assembleX3(
        payloads(parts, skip: {6}),
        parts.length,
      );
      expect(content.records.map((r) => r.id), [
        13, 12, 11, 10, 9, 8, 7, 5, 4, 3, 1, //
      ]);
      expect(content.run, 5);
      // Record 6 starts in part 5 but is not whole: 7 is the lowest.
      expect(content.lowestInRun, 7);
      expect(content.retentionComplete, isTrue);
    });

    test('a record at the end of the run waits for the next part', () {
      // Part 4 ends with record 7; without part 5 it may go on.
      final content = BbsProtocol.assembleX3(
        payloads(parts, skip: {5}),
        parts.length,
      );
      expect(content.run, 4);
      expect(content.records.map((r) => r.id), contains(8));
      expect(content.records.map((r) => r.id), isNot(contains(7)));
      expect(content.lowestInRun, 8);
    });

    test('without part 1 there is no run and no retention', () {
      final content = BbsProtocol.assembleX3(
        payloads(parts, skip: {1}),
        parts.length,
      );
      expect(content.run, 0);
      expect(content.lowestInRun, isNull);
      expect(content.retentionComplete, isFalse);
      expect(content.records.map((r) => r.id).first, 13);
    });

    test('a split record without its first part is left out', () {
      final content = BbsProtocol.assembleX3(
        payloads(parts, skip: {2}),
        parts.length,
      );
      expect(content.records.map((r) => r.id), isNot(contains(13)));
      expect(content.records.map((r) => r.id).first, 12);
      expect(content.run, 1);
      expect(content.retentionComplete, isFalse);
    });
  });
}

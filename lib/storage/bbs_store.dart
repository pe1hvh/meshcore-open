import '../models/bbs_board.dart';
import '../models/bbs_message.dart';
import '../services/bbs/bbs_protocol.dart';
import 'bbs_store_stub.dart'
    if (dart.library.io) 'bbs_store_io.dart'
    as platform;

/// Local copy of meshcore-gui BBS boards, keyed by the first 10 hex chars of
/// the connected radio ([deviceKey]) and the BBS node's public key ([bbsKey]).
abstract class BbsStore {
  /// `null` on web, where the BBS is not supported.
  static Future<BbsStore?> open() => platform.createBbsStore();

  Future<BbsBoard?> board(String deviceKey, String bbsKey);

  /// Stores the categories from a `!h` reply.
  Future<void> saveCategories(
    String deviceKey,
    String bbsKey,
    List<BbsCategory> categories,
  );

  /// Stores the delivery settings from a `!h x` reply.
  Future<void> saveDelivery(
    String deviceKey,
    String bbsKey,
    BbsDeliverySettings delivery,
  );

  /// Public keys of the BBS nodes this radio has a board of.
  Future<List<String>> bbsKeys(String deviceKey);

  /// Applies a (possibly partial) `!x` reply: stores its records, removes
  /// deleted ids and advances the cursors. Returns `false` when the epoch
  /// changed: the local copy is then discarded and the sync must start
  /// again from `!x 0 0`.
  Future<bool> applySync(
    String deviceKey,
    String bbsKey,
    BbsSyncReply reply, {
    required int syncedAt,
  });

  /// Stores the records of an `X3` session part: an id already present is
  /// left as it is, [deletedIds] are removed, and [retention] (when given)
  /// replaces the stored retention. The cursors do not move. Sets the epoch
  /// of a board that has none; returns `false` (and stores nothing) when
  /// the board has another epoch.
  Future<bool> storeRecords(
    String deviceKey,
    String bbsKey, {
    required String epoch,
    required List<BbsSyncRecord> records,
    List<int> deletedIds = const [],
    Map<String, int>? retention,
  });

  /// Stores the cursors after an `X3` session: `since_id` ([lastId]),
  /// `since_del` ([deletionSeq]), [upto] and [windowTop]; [syncedAt] is
  /// stored as the time of the last completed sync when given.
  Future<void> saveSyncCursors(
    String deviceKey,
    String bbsKey, {
    required int lastId,
    required int deletionSeq,
    required int upto,
    required int windowTop,
    int? syncedAt,
  });

  /// Discards the local copy because the BBS reports another [epoch]; the
  /// next sync starts from `!xs 0 0 0`.
  Future<void> resetEpoch(String deviceKey, String bbsKey, String epoch);

  /// Stores the route this radio used for its own `!p` that the BBS
  /// confirmed as message [id]. Kept apart from the messages, which only
  /// arrive with the next sync; removed with the message or the epoch.
  Future<void> savePostPath(
    String deviceKey,
    String bbsKey,
    int id, {
    required int pathLength,
    required int pathHashWidth,
    required List<int> pathBytes,
  });

  /// Messages newest first, optionally of one category (full name).
  Future<List<BbsMessage>> messages(
    String deviceKey,
    String bbsKey, {
    String? category,
  });

  /// Removes messages older than their category's retention; returns the
  /// number removed.
  Future<int> purgeExpired(String deviceKey, String bbsKey, {required int now});

  Future<void> close();
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../helpers/utf8_length_limiter.dart';
import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import '../models/bbs_board.dart';
import '../models/bbs_message.dart';
import '../models/channel_message.dart';
import '../models/contact.dart';
import '../services/bbs/bbs_protocol.dart';
import '../services/bbs/bbs_sync_service.dart';
import '../storage/prefs_manager.dart';
import '../theme/mesh_theme.dart';
import '../utils/platform_info.dart';
import '../utils/radio_guard.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/chat_send_pipeline.dart' show copyChatMessageText;
import '../widgets/chat_day_separator.dart';
import '../widgets/empty_state.dart';
import '../widgets/mesh_ui.dart';
import 'channel_message_path_screen.dart';

/// Preference: show each message's BBS id, so people can refer to it.
const String bbsShowNumbersKey = 'bbs_show_message_numbers';

/// Text on [MeshPalette.signal], the green of a successful post; white
/// text is not readable on it.
const Color _onSignal = Color(0xFF052E16);

/// Whether the BBS is supported here: not on web, where there is no store,
/// and not in a widget tree built without the sync service.
bool bbsAvailable(BuildContext context) {
  try {
    return context.read<BbsSyncService?>() != null;
  } on ProviderNotFoundException {
    return false;
  }
}

/// Local copy of a meshcore-gui BBS: one tab for all messages and one per
/// category, newest first. Opening the screen fetches the categories and new
/// messages; pulling down fetches new messages. Without a radio the stored
/// messages stay readable.
class BbsScreen extends StatefulWidget {
  const BbsScreen({super.key, required this.contact});

  final Contact contact;

  @override
  State<BbsScreen> createState() => _BbsScreenState();
}

class _BbsScreenState extends State<BbsScreen> {
  BbsBoard? _board;
  List<BbsMessage> _messages = const [];
  bool _loaded = false;
  bool _showNumbers = PrefsManager.instance.getBool(bbsShowNumbersKey) ?? false;

  String get _bbsKey => widget.contact.publicKeyHex;

  BbsSyncService? _service;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_service != null) return;
    _service = context.read<BbsSyncService?>();
    _revision = _service?.revision(_bbsKey) ?? 0;
    _service?.addListener(_onServiceChanged);
  }

  @override
  void dispose() {
    _service?.removeListener(_onServiceChanged);
    super.dispose();
  }

  /// Reloads the list while a sync stores messages part by part.
  void _onServiceChanged() {
    final revision = _service?.revision(_bbsKey) ?? 0;
    if (revision == _revision) return;
    _revision = revision;
    unawaited(_load());
  }

  /// Opening fetches new messages; the categories only when none are known
  /// yet or the BBS reports an unknown one.
  Future<void> _open() async {
    await _load();
    if (!mounted || isRadioReadOnly(context.read<MeshCoreConnector>())) {
      return;
    }
    await _sync();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final service = context.read<BbsSyncService?>()!;
    final device = service.deviceKey;
    final board = device == null
        ? null
        : await service.store.board(device, _bbsKey);
    final messages = device == null
        ? const <BbsMessage>[]
        : await service.store.messages(device, _bbsKey);
    if (!mounted) return;
    setState(() {
      _board = board;
      _messages = messages;
      _loaded = true;
    });
  }

  /// With [quiet] the result is not reported, so the message of the action
  /// that started this sync stays visible.
  Future<void> _sync({
    bool refreshCategories = false,
    bool quiet = false,
  }) async {
    final connector = context.read<MeshCoreConnector>();
    if (!ensureRadioConnected(context)) return;
    final contact = connector.contacts.firstWhere(
      (c) => c.publicKeyHex == _bbsKey,
      orElse: () => widget.contact,
    );
    final result = await context.read<BbsSyncService?>()!.sync(
      contact,
      refreshCategories: refreshCategories,
    );
    if (!mounted) return;
    await _load();
    if (!mounted || quiet) return;
    final hasBoard = _board?.categories.isNotEmpty ?? false;
    final message = switch (result) {
      BbsSyncResult.done => null,
      BbsSyncResult.incomplete => context.l10n.bbs_incomplete,
      BbsSyncResult.noReply => hasBoard ? context.l10n.bbs_noReplyTitle : null,
      BbsSyncResult.failed => hasBoard ? context.l10n.bbs_failed : null,
    };
    if (message != null) {
      showDismissibleSnackBar(context, content: Text(message));
    }
  }

  Future<void> _post(BbsCategory initial) async {
    final draft = await showDialog<(BbsCategory, String)>(
      context: context,
      builder: (context) =>
          _BbsPostDialog(categories: _board!.categories, initial: initial),
    );
    if (draft == null || !mounted || !ensureRadioConnected(context)) return;
    final connector = context.read<MeshCoreConnector>();
    final contact = connector.contacts.firstWhere(
      (c) => c.publicKeyHex == _bbsKey,
      orElse: () => widget.contact,
    );
    final outcome = await context.read<BbsSyncService?>()!.post(
      contact,
      draft.$1.abbreviation,
      draft.$2,
    );
    if (!mounted) return;
    if (outcome.result == BbsPostResult.posted) {
      showDismissibleSnackBar(
        context,
        backgroundColor: MeshPalette.signal,
        content: Text(
          context.l10n.bbs_posted(outcome.id!),
          style: const TextStyle(
            color: _onSignal,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    } else {
      showDismissibleSnackBar(
        context,
        content: Text(switch (outcome.result) {
          BbsPostResult.rejected => context.l10n.bbs_postRejected(
            outcome.reply ?? '',
          ),
          BbsPostResult.noReply => context.l10n.bbs_postNoReply,
          _ => context.l10n.bbs_failed,
        }),
      );
    }
    if (outcome.result == BbsPostResult.posted ||
        outcome.result == BbsPostResult.noReply) {
      await _sync(quiet: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = context.watch<BbsSyncService?>()!;
    final readOnly = context.radioReadOnly;
    final syncing = service.isSyncing(_bbsKey);
    final posting = service.isPosting(_bbsKey);
    final categories = _board?.categories ?? const <BbsCategory>[];
    final title = AdaptiveAppBarTitle(
      context.l10n.bbs_title(widget.contact.name),
    );
    final refresh = IconButton(
      tooltip: context.l10n.bbs_sync,
      onPressed: readOnly || syncing || posting
          ? null
          : () => unawaited(_sync()),
      icon: syncing || posting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
    );

    if (!_loaded || categories.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: title, centerTitle: true, actions: [refresh]),
        body: SafeArea(child: _buildWithoutBoard(service, syncing, readOnly)),
      );
    }

    return DefaultTabController(
      length: categories.length + 1,
      child: Scaffold(
        appBar: AppBar(
          title: title,
          centerTitle: true,
          actions: [
            refresh,
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (_) {
                setState(() => _showNumbers = !_showNumbers);
                unawaited(
                  PrefsManager.instance.setBool(
                    bbsShowNumbersKey,
                    _showNumbers,
                  ),
                );
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'numbers',
                  child: MeshMenuItemRow(
                    icon: _showNumbers
                        ? Icons.check_box
                        : Icons.check_box_outline_blank,
                    label: context.l10n.bbs_showNumbers,
                  ),
                ),
              ],
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: context.l10n.bbs_tabAll),
              for (final category in categories) Tab(text: category.name),
            ],
          ),
        ),
        floatingActionButton: readOnly
            ? null
            : Builder(
                builder: (context) => FloatingActionButton.extended(
                  tooltip: context.l10n.bbs_postTitle,
                  onPressed: syncing || posting
                      ? null
                      : () {
                          // The category of the open tab; the All tab
                          // starts with the first category.
                          final tab = DefaultTabController.of(context).index;
                          unawaited(_post(categories[tab == 0 ? 0 : tab - 1]));
                        },
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(context.l10n.bbs_post),
                ),
              ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_progressText(service.progress(_bbsKey)) case final text?)
                _ProgressLine(text: text),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildList(null, readOnly),
                    for (final category in categories)
                      _buildList(category, readOnly),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The actions of a message, as the chat offers them for a DM. Path and
  /// map only for messages this radio posted: of other posts the route to
  /// the BBS is not known here.
  void _showMessageActions(BbsMessage message) {
    showMeshSheet(
      context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BottomSheetHeader(
                title: message.text.characters.length > 40
                    ? '${message.text.characters.take(40)}…'
                    : message.text,
              ),
              if (message.hasPath)
                ListTile(
                  leading: const Icon(Icons.route),
                  title: Text(context.l10n.chat_path),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openMessagePath(message);
                  },
                ),
              if (message.pathBytes?.isNotEmpty ?? false)
                ListTile(
                  leading: const Icon(Icons.map_outlined),
                  title: Text(context.l10n.chat_viewPathOnMap),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openMessagePath(message, openMap: true);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.copy),
                title: Text(context.l10n.common_copy),
                onTap: () {
                  Navigator.pop(sheetContext);
                  copyChatMessageText(context, message.text);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Shows the stored route of an own post on the path screens of the chat.
  void _openMessagePath(BbsMessage message, {bool openMap = false}) {
    final pathMessage = ChannelMessage(
      senderKey: null,
      senderName: message.sender,
      text: message.text,
      timestamp: message.time.toLocal(),
      isOutgoing: true,
      status: ChannelMessageStatus.sent,
      repeatCount: 0,
      pathLength: message.pathLength,
      pathHashWidth: message.pathHashWidth,
      pathBytes: message.pathBytes,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => openMap
            ? ChannelMessagePathMapScreen(message: pathMessage)
            : ChannelMessagePathScreen(message: pathMessage),
      ),
    );
  }

  /// What a running request is doing, for the line under the tabs; `null`
  /// when none runs.
  String? _progressText(BbsSyncProgress? progress) {
    if (progress == null) return null;
    final l10n = context.l10n;
    return switch (progress.stage) {
      BbsSyncStage.requestSent => l10n.bbs_progressSent,
      BbsSyncStage.waiting => l10n.bbs_progressWaiting,
      BbsSyncStage.receiving when progress.total > 0 =>
        l10n.bbs_progressReceiving(progress.received, progress.total),
      BbsSyncStage.receiving => l10n.bbs_progressWaiting,
      BbsSyncStage.resuming => l10n.bbs_progressResuming(progress.received),
      BbsSyncStage.parts when progress.round > 0 =>
        l10n.bbs_progressPartsRepair(
          progress.received,
          progress.total,
          progress.round,
        ),
      BbsSyncStage.parts => l10n.bbs_progressParts(
        progress.received,
        progress.total,
      ),
    };
  }

  Widget _buildWithoutBoard(
    BbsSyncService service,
    bool syncing,
    bool readOnly,
  ) {
    if (!_loaded || syncing) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            if (_loaded) ...[
              const SizedBox(height: 16),
              Text(
                _progressText(service.progress(_bbsKey)) ??
                    context.l10n.bbs_fetching,
              ),
            ],
          ],
        ),
      );
    }
    final failed = service.lastResult(_bbsKey) == BbsSyncResult.failed;
    return EmptyState(
      icon: failed ? Icons.sync_problem : Icons.lock_outline,
      title: failed ? context.l10n.bbs_failed : context.l10n.bbs_noReplyTitle,
      subtitle: failed ? null : context.l10n.bbs_noReplySubtitle,
      action: FilledButton.icon(
        onPressed: readOnly
            ? null
            : () => unawaited(_sync(refreshCategories: true)),
        icon: const Icon(Icons.refresh),
        label: Text(context.l10n.common_retry),
      ),
    );
  }

  Widget _buildList(BbsCategory? category, bool readOnly) {
    final messages = category == null
        ? _messages
        : _messages.where((m) => m.category == category.name).toList();
    final retention = category == null
        ? null
        : _board!.retentionDaysFor(category.name);
    return RefreshIndicator(
      onRefresh: readOnly ? () async {} : _sync,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Room for the Post button below the last message.
          padding: EdgeInsets.only(bottom: readOnly ? 16 : 88),
          children: [
            if (retention != null) _RetentionLabel(days: retention),
            if (messages.isEmpty)
              SizedBox(
                height: constraints.maxHeight * 0.8,
                child: EmptyState(
                  icon: Icons.forum_outlined,
                  title: context.l10n.bbs_emptyTitle,
                  subtitle: context.l10n.bbs_emptySubtitle,
                ),
              )
            else
              for (final message in messages)
                _BbsMessageCard(
                  message: message,
                  showCategory: category == null,
                  showNumber: _showNumbers,
                  onActions: () => _showMessageActions(message),
                ),
          ],
        ),
      ),
    );
  }
}

class _RetentionLabel extends StatelessWidget {
  const _RetentionLabel({required this.days});

  final int days;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Icon(Icons.schedule, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              days == 0
                  ? context.l10n.bbs_retentionForever
                  : context.l10n.bbs_retentionDays(days),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _BbsMessageCard extends StatelessWidget {
  const _BbsMessageCard({
    required this.message,
    required this.showCategory,
    required this.showNumber,
    required this.onActions,
  });

  final BbsMessage message;
  final bool showCategory;
  final bool showNumber;

  /// Opens the actions of the message: long press, or right click on
  /// desktop.
  final VoidCallback onActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meta = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final time = message.time;
    return MeshCard(
      onLongPress: onActions,
      onSecondaryTap: PlatformInfo.isDesktop ? onActions : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sender and time share a line while they fit, else the time
          // moves below.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    if (showNumber)
                      TextSpan(
                        text: '#${message.id}  ',
                        style: MeshTheme.mono(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    TextSpan(text: message.sender),
                  ],
                ),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${formatChatDayLabel(context, time)} '
                '${formatChatTime(context, time)}',
                style: meta,
              ),
            ],
          ),
          if (showCategory) Text(message.category, style: meta),
          const SizedBox(height: 6),
          // Plain text: selectable text would take the long press that
          // opens the actions; copying is one of them.
          Text(message.text, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

/// Category choice and text for one `!p`. Returns the chosen category and
/// the text, or `null` when cancelled.
class _BbsPostDialog extends StatefulWidget {
  const _BbsPostDialog({required this.categories, required this.initial});

  final List<BbsCategory> categories;
  final BbsCategory initial;

  @override
  State<_BbsPostDialog> createState() => _BbsPostDialogState();
}

class _BbsPostDialogState extends State<_BbsPostDialog> {
  late BbsCategory _category = widget.initial;
  final TextEditingController _text = TextEditingController();

  /// Bytes the whole `!p` command takes in one DM.
  int _bytes(String text) => utf8
      .encode(
        BbsProtocol.postCommand(
          _category.abbreviation,
          BbsSyncService.postText(text),
        ),
      )
      .length;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final limit = maxContactMessageBytes();
    final text = _text.text;
    final used = _bytes(text);
    final canPost = BbsSyncService.postText(text).isNotEmpty && used <= limit;
    return AlertDialog(
      title: Text(context.l10n.bbs_postTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<BbsCategory>(
              initialValue: _category,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.l10n.bbs_postCategory,
              ),
              items: [
                for (final category in widget.categories)
                  DropdownMenuItem(
                    value: category,
                    child: Text(category.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _category = value);
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                labelText: context.l10n.bbs_postMessage,
                counterText: '$used / $limit',
              ),
              inputFormatters: [
                Utf8LengthLimitingTextInputFormatter(
                  limit,
                  encoder: (value) => BbsProtocol.postCommand(
                    _category.abbreviation,
                    BbsSyncService.postText(value),
                  ),
                ),
              ],
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.common_cancel),
        ),
        FilledButton(
          onPressed: canPost
              ? () => Navigator.pop(context, (_category, text))
              : null,
          child: Text(context.l10n.bbs_post),
        ),
      ],
    );
  }
}

/// One line of text under the tabs while a request to the BBS runs.
class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

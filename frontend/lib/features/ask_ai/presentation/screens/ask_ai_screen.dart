import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/errors/app_exception.dart';
import '../../../../data/letter_facts.dart';
import '../../../../data/tajweed_rules.dart';
import '../../../../models/after_clip.dart';
import '../../../../models/assistant_answer.dart';
import '../../../../models/ayah.dart';
import '../../../../models/qari.dart';
import '../../../../models/tajweed_rule.dart';
import '../../../../models/surah.dart';
import '../../../../routes/route_names.dart';
import '../../../../services/quran_text_repository.dart';
import '../../../../services/rattil_request_parser.dart';
import '../../../../services/rattil_service.dart';
import '../../../../services/api_config.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/audio/qari_player_controller.dart';
import '../../../../shared/widgets/feedback/app_bottom_sheet.dart';
import '../../../../shared/widgets/feedback/app_snackbar.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/ui/mixed_text.dart';
import '../../../../shared/ui/ornaments.dart';
import '../../../../shared/ui/photo.dart';
import '../../../../shared/ui/smooth_size.dart';
import '../../../../shared/ui/system_bars.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../coach/coach_parts.dart';
import '../coach/letter_pair_screen.dart';
import '../rattil_player.dart';
import '../widgets/rattil_widgets.dart';

/// Rattil AI — reference recitations (FR-15 to FR-19) and questions about
/// reciting. A typed message is read first by [RattilRequestParser] --
/// rule-based, tested, instant and offline -- into a surah or ayat, a reciter,
/// a player command or a Tajweed rule. Only a message it cannot read goes to
/// Rattil's assistant (Google Gemini, through the backend), and whatever that
/// asks to do is validated by the same parser before anything plays. The
/// reciter can also be picked on screen (FR-16), and the ayah being recited is
/// shown as it plays.
///
/// It is laid out as a listening room rather than a chat window: reciters as
/// name plates always in reach, answers as study notes, and every player
/// control (once, continue, repeat; slow, normal, fast) visible rather than
/// only typeable.
class AskAiScreen extends StatefulWidget {
  /// Tests bring their own server and players.
  final RattilService? service;
  final QariPlayerController Function()? newPlayer;
  const AskAiScreen({super.key, this.service, this.newPlayer});

  @override
  State<AskAiScreen> createState() => _AskAiScreenState();
}

class _ChatMessage {
  final bool fromUser;
  final String text;
  /// The recitation this message brought. It is the page's, not the card's: a
  /// card that is scrolled away is thrown out, and took the sound with it.
  final QariPlayerController? player;

  /// A Tajweed rule this message explains, to open in the library.
  final TajweedRule? rule;

  /// Letters this message explains, drawn beneath it.
  final List<String> letters;

  /// The question this answers, when Google's model wrote the answer: only
  /// those can be reported. The app's own answers are fixed and tested.
  final String? question;

  const _ChatMessage({
    required this.fromUser,
    required this.text,
    this.player,
    this.rule,
    this.letters = const [],
    this.question,
  });
}

/// Suggested starts, grouped by what the reciter wants to do. Each one is a
/// message the parser or the assistant genuinely handles.
const _promptGroups = [
  ('Listen', ['Al-Fatihah', 'Ayat al-Kursi on loop', 'Al-Ikhlas by Alafasy', 'Al-Mulk slowly']),
  ('Learn', ['What is Ghunnah?', 'Difference between ص and س', 'What is Madd?', 'What is Qalqalah?']),
  ('Your practice', ['What should I practise next?']),
];

enum _LibraryStatus { loading, ready, failed }

class _AskAiScreenState extends State<AskAiScreen> {
  late final RattilService _rattil = widget.service ?? Services.rattil;
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<_ChatMessage> _messages = [];

  List<Qari> _qaris = const [];
  List<Surah> _surahs = const [];
  _LibraryStatus _status = _LibraryStatus.loading;

  /// Without reciters until they are loaded: questions about a rule or a letter
  /// need no server.
  late RattilRequestParser _parser = _parserWith(const []);
  Future<void> _library = Future.value();

  /// The header folds while the conversation is scrolled, and wakes while a
  /// Qari is reciting. Both are plain flags; nothing here invents motion.
  bool _collapsed = false;
  bool _reciting = false;

  /// The reciter picked on screen (FR-16): who plays when a message names no
  /// one. Starts on whoever has the most of the Quran.
  Qari? _selectedQari;

  /// The last request that played, so picking another reciter can play the
  /// same ayat in their voice.
  RattilRequest? _lastRequest;

  /// Every recitation in the conversation; one of them sounds at a time.
  final List<QariPlayerController> _players = [];

  /// The player typed commands go to: the one last heard, or put on screen.
  QariPlayerController? _activePlayer;

  /// The answers reported since the page was opened.
  final Set<_ChatMessage> _reported = {};

  /// Waiting on Rattil's assistant.
  bool _thinking = false;

  /// The server said it has no assistant configured. Not asked again this
  /// visit: the answer will not change until the server restarts with a key.
  bool _assistantOff = false;

  @override
  void initState() {
    super.initState();
    _surahs = Services.surah.surahs;
    _library = _loadLibrary();
  }

  // The rules library is bundled with the app, so questions about a rule are
  // answered offline and from the same text the library shows.
  RattilRequestParser _parserWith(List<Qari> qaris) =>
      RattilRequestParser(surahs: Services.surah.surahs, qaris: qaris, rules: tajweedRules);

  /// Loads the reciters and surah list. It used to mark the screen "ready"
  /// even when this failed, so a green status sat beside an error; the status
  /// now says what actually happened, and a failure can be retried.
  /// The Retry beside "Offline": look for the server again, then reload. A
  /// button that only repeated the same failing call would be a lie.
  Future<void> _retryLibrary() async {
    setState(() => _status = _LibraryStatus.loading);
    await ApiConfig.ensureReachable(force: true);
    if (!mounted) return;
    _library = _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    setState(() => _status = _LibraryStatus.loading);
    try {
      final qaris = await _rattil.getQaris();
      if (!mounted) return;
      setState(() {
        _qaris = qaris;
        _parser = _parserWith(qaris);
        _selectedQari =
            qaris.isEmpty ? null : qaris.reduce((a, b) => b.availableSurahs.length > a.availableSurahs.length ? b : a);
        _status = _LibraryStatus.ready;
        _messages.removeWhere((m) => !m.fromUser && m.text == _unreachable);
        // No welcome paragraph: the resting screen already asks the
        // question, and who has which surahs is on the reciter sheet.
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _LibraryStatus.failed;
        if (_messages.isEmpty) _messages.add(const _ChatMessage(fromUser: false, text: _unreachable));
      });
    }
  }

  static const _unreachable = 'The reciters could not be reached. Check your connection, then tap Retry above. '
      'Questions about a Tajweed rule or a letter are answered without them.';

  /// What the server takes in one message.
  static const _longestMessage = 600;

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    for (final player in _players) {
      player.dispose();
    }
    super.dispose();
  }

  void _say(_ChatMessage message) {
    if (!mounted) return;
    setState(() => _messages.add(message));
    _scrollToEnd();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty || _thinking) return;
    HapticFeedback.selectionClick();
    _controller.clear();
    setState(() => _messages.add(_ChatMessage(fromUser: true, text: text)));
    _scrollToEnd();

    // The parser decides, and never plays a different reciter from the one
    // asked for -- it says who has the surah instead.
    // FLOW-RATTIL 01 [Frontend]: User ka jumla pehle app ka apna parser parhta hai (koi AI nahi,
    //   foran jawab).
    //   Agla: 02, ask_ai_screen.dart
    var request = _parser.parse(text);
    if (_qaris.isEmpty && request.isPlayable && !request.question) {
      // To be recited, so the reciters are needed: they may be on their way.
      if (_status == _LibraryStatus.loading) {
        setState(() => _thinking = true);
        await _library;
        if (!mounted) return;
        setState(() => _thinking = false);
      }
      if (_qaris.isEmpty) return _say(const _ChatMessage(fromUser: false, text: _unreachable));
      request = _parser.parse(text);
    }
    final reply = _parser.decide(request, preferred: _selectedQari);
    // Only what the rules could not read goes to the assistant: everything
    // they can handle stays instant, free, offline and tested.
    // FLOW-RATTIL 02 [Frontend]: Parser samajh gaya to 03 par. Na samjha to Gemini se poocho (B1).
    //   Agla: 03, ask_ai_screen.dart
    if (reply.unread && !_assistantOff) {
      if (text.length > _longestMessage) {
        return _say(const _ChatMessage(
            fromUser: false, text: 'That is too long for me to read at once. Ask it in fewer than $_longestMessage characters.'));
      }
      await _askAssistant(text, fallback: reply.message!);
      return;
    }
    await _play(request, reply);
  }

  /// Rattil's assistant (Google Gemini, via the backend), for a message the
  /// app's own parser could not read.
  ///
  /// Whatever it asks to do goes back through the parser's own [decide] --
  /// the same validation a typed request gets.
  Future<void> _askAssistant(String text, {required String fallback}) async {
    setState(() => _thinking = true);
    _scrollToEnd();

    AssistantAnswer? answer;
    String? failure;
    try {
      // FLOW-RATTIL B1 [Frontend]: Mushkil sawal server ko bhejna (Gemini ke liye).
      //   Agla: B2, assistant.py
      answer = await _rattil.ask(text, history: _historyForAssistant());
    } on AppException catch (e) {
      // Without an assistant the parser's own reply is all there is. Any other
      // failure is said as it is, and not as a message that was not understood.
      if (e.statusCode == 503 && e.message.contains('GEMINI_API_KEY')) {
        _assistantOff = true;
      } else {
        failure = e.message;
      }
    } catch (_) {
      failure = 'That could not be answered just now. Try again in a moment.';
    }
    if (!mounted) return;
    setState(() => _thinking = false);

    if (answer == null || (answer.reply.isEmpty && answer.actions.isEmpty)) {
      return _say(_ChatMessage(fromUser: false, text: failure ?? fallback));
    }
    if (answer.reply.isNotEmpty) _say(_ChatMessage(fromUser: false, text: answer.reply, question: text));
    for (final action in answer.actions) {
      switch (action) {
        case PlayAction():
          final surah = _surahs.where((s) => s.number == action.surah).firstOrNull;
          final qari = _qaris.where((q) => q.qariId == action.qariId).firstOrNull;
          if (surah == null || qari == null) continue;
          final request = RattilRequest(surah: surah, qari: qari, ayahStart: action.ayahStart, ayahEnd: action.ayahEnd);
          // FLOW-RATTIL B6 [Frontend]: Gemini tilawat chalane ka kahe to bhi app ka parser pehle
          //   usay check karta hai, phir 03.
          await _play(request, _parser.decide(request));
        case RuleAction():
          final rule = tajweedRules
              .where((r) => r.title.toLowerCase().startsWith(action.rule.toLowerCase()))
              .firstOrNull;
          if (rule == null) continue;
          final request = RattilRequest(rule: rule);
          await _play(request, _parser.decide(request));
      }
    }
  }

  /// The last few turns, oldest first, for the assistant's context. The
  /// newest user message is excluded: it is sent as the message itself.
  List<Map<String, String>> _historyForAssistant() {
    final turns = <Map<String, String>>[];
    for (final m in _messages.take(_messages.length - 1)) {
      if (m.text.isEmpty || m.text == _unreachable) continue;
      final text = m.text.length > 1200 ? m.text.substring(0, 1200) : m.text;
      turns.add({'role': m.fromUser ? 'user' : 'model', 'text': text});
    }
    return turns.length > 6 ? turns.sublist(turns.length - 6) : turns;
  }

  /// Picking a reciter (FR-16): the default from now on, and -- if something
  /// has already played -- the same ayat again in their voice.
  Future<void> _pickQari(Qari qari) async {
    if (_selectedQari?.qariId == qari.qariId) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedQari = qari);
    final last = _lastRequest;
    if (last == null) return;
    final again = last.withQari(qari);
    await _play(again, _parser.decide(again));
  }

  Future<void> _play(RattilRequest request, RattilReply reply) async {
    // A command for the player already on screen (FR-18).
    if (reply.controls) {
      final player = _activePlayer;
      return _say(_ChatMessage(
        fromUser: false,
        text: player == null
            ? 'Nothing is playing yet. Ask for a surah or ayat first.'
            : await carryOut(player, reply.commands, times: reply.times),
      ));
    }
    // A Tajweed rule, answered from the library, with a way into it.
    if (reply.rule != null) {
      return _say(_ChatMessage(fromUser: false, text: reply.message!, rule: reply.rule));
    }
    if (!reply.plays) {
      return _say(_ChatMessage(fromUser: false, text: reply.message!, letters: reply.letters));
    }
    if (request.isPlayable) _lastRequest = request;

    try {
      // FLOW-RATTIL 03 [Frontend]: Server se Qari ki audio ke links mangna.
      //   Agla: 04, rattil.py
      final result = await _rattil.getRecitation(
        qariId: reply.qari!.qariId,
        surah: reply.surah!.number,
        // FR-19: particular ayat, when asked for.
        ayahStart: reply.ayahStart,
        ayahEnd: reply.ayahEnd,
      );
      if (!mounted) return;
      if (result.clips.isEmpty) {
        return _say(_ChatMessage(fromUser: false, text: 'There is no recording of ${reply.label} by ${result.qariName} here yet.'));
      }
      final said = '${reply.label}, recited by ${result.qariName}${reply.times == null ? '' : ', ${reply.times} times'}.';
      _say(_ChatMessage(
        fromUser: false,
        text: reply.note == null ? said : '${reply.note}\n$said',
        player: _newPlayer(result, reply),
      ));
    } on AppException catch (e) {
      _say(_ChatMessage(fromUser: false, text: e.message));
    } catch (_) {
      _say(const _ChatMessage(fromUser: false, text: 'That recitation could not be loaded. Try again in a moment.'));
    }
  }

  /// A player for [recitation], set as the request asked: slower, looping.
  QariPlayerController _newPlayer(RecitationResult recitation, RattilReply reply) {
    final player = (widget.newPlayer ?? QariPlayerController.new)()
      ..open(recitation)
      ..setAfterClip(AfterClip.stop);
    if (reply.commands.contains(RattilCommand.slower)) player.setSpeed(QariSpeed.slow);
    if (reply.times case final times?) {
      player.repeatFor(times, whole: true);
    } else if (reply.commands.contains(RattilCommand.loop)) {
      player.setAfterClip(AfterClip.repeatOne);
    } else if (reply.commands.contains(RattilCommand.playOn)) {
      player.setAfterClip(AfterClip.continueOn);
    }
    _players.add(player);
    _activePlayer = player;
    player.addListener(_onPlayers);
    return player;
  }

  /// The header is only awake while a player is really sounding, and typed
  /// commands go to that one.
  void _onPlayers() {
    final sounding = _players.where((p) => p.playing).firstOrNull;
    if (sounding != null) _activePlayer = sounding;
    if ((sounding != null) != _reciting && mounted) setState(() => _reciting = sounding != null);
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final end = _scrollController.position.maxScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) return _scrollController.jumpTo(end);
      _scrollController.animateTo(end, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final conversationStarted = _messages.any((m) => m.fromUser);
    final restingWithPrompts = !conversationStarted && _status == _LibraryStatus.ready;
    // Plain Column, not a CustomScrollView with a pinned SliverAppBar: that
    // arrangement rendered nothing at all on a real phone (the Scaffold
    // painted, the scrolling area stayed empty) while behaving on the web.
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          _RattilHeader(
            topPadding: top,
            status: _status,
            onRetry: _retryLibrary,
            collapsed: _collapsed,
            reciting: _reciting,
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding,
                  AppSpacing.lg,
                  AppSpacing.screenPadding,
                  AppSpacing.md,
                ),
                children: [
                  if (restingWithPrompts)
                    _RestingLead(qaris: _qaris, selected: _selectedQari, onQari: _pickQari, onPick: _send),
                  for (final message in _messages)
                    _Message(
                      message: message,
                      reported: _reported.contains(message),
                      onReport: () => _report(message),
                    ),
                  if (_thinking)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: Semantics(
                        liveRegion: true,
                        child: Row(
                          children: [
                            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            const SizedBox(width: 10),
                            Text('Rattil is thinking', style: Theme.of(context).textTheme.bodyMedium),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (conversationStarted && _status == _LibraryStatus.ready) _PromptStrip(onPick: _send),
          // On the first page the Qari card already says who recites.
          if (_qaris.isNotEmpty && !restingWithPrompts)
            _ReciterRow(
              qari: _selectedQari,
              totalSurahs: _surahs.length,
              onTap: _openReciterSheet,
            ),
          _Composer(controller: _controller, onSend: _send),
        ],
      ),
    );
  }

  /// Folds the header once the reader has scrolled past the first lines.
  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final past = notification.metrics.pixels > 28;
    if (past != _collapsed) setState(() => _collapsed = past);
    return false;
  }

  Future<void> _report(_ChatMessage message) async {
    final reason = await AppBottomSheet.show<ReportReason>(
      context,
      title: 'What is wrong with this answer?',
      child: Builder(
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your question and this answer are sent to the MakharijPro team.',
              style: Theme.of(sheetContext).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final reason in ReportReason.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(reason.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(sheetContext).pop(reason),
              ),
          ],
        ),
      ),
    );
    if (reason == null) return;
    try {
      await _rattil.reportAnswer(question: message.question!, answer: message.text, reason: reason);
      if (!mounted) return;
      setState(() => _reported.add(message));
      AppSnackbar.show(context, 'Thank you. The answer was reported.');
    } catch (e) {
      if (!mounted) return;
      AppSnackbar.show(
        context,
        e is AppException ? e.message : 'Your report could not be sent just now. Try again in a moment.',
        isError: true,
      );
    }
  }

  /// The three reciters, on demand. FR-16 unchanged: picking one makes them
  /// the default and replays the last request in their voice.
  Future<void> _openReciterSheet() async {
    final picked = await AppBottomSheet.show<Qari>(
      context,
      title: 'Choose a reciter',
      child: _ReciterSheet(qaris: _qaris, selected: _selectedQari, totalSurahs: _surahs.length),
    );
    if (picked != null) await _pickQari(picked);
  }
}

// ── Header ───────────────────────────────────────────────────────────────────

class _RattilHeader extends StatelessWidget {
  final double topPadding;
  final _LibraryStatus status;
  final VoidCallback onRetry;

  /// Folded while the conversation is scrolled.
  final bool collapsed;

  /// True only while a Qari is actually sounding.
  final bool reciting;

  const _RattilHeader({
    required this.topPadding,
    required this.status,
    required this.onRetry,
    required this.collapsed,
    required this.reciting,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 300);
    final line = collapsed
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              'Listen to a Qari, or ask about Tajweed.',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textOnPhotoSecondary),
            ),
          );
    // The Mushaf is laid into the deep green at low opacity: it gives the
    // header its material without becoming the thing you look at first.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemBars.photo,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        height: topPadding + (collapsed ? 62 : 134),
        decoration: BoxDecoration(color: AppColors.brandDeep),
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: 0.30,
                child: AppPhoto(AppPhotos.quranGreenCloth, alignment: const Alignment(0, 0.25)),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppColors.brandDeep.withValues(alpha: 0.72),
                      AppColors.brandDeep.withValues(alpha: 0.94),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 14,
                bottom: 0,
                child: ExcludeSemantics(
                  child: Text(
                    'رَتِّل',
                    textDirection: TextDirection.rtl,
                    style: AppTypography.quran(fontSize: 58, color: AppColors.gold, height: 1.6)
                        .copyWith(color: AppColors.gold.withValues(alpha: 0.17)),
                  ),
                ),
              ),
              Positioned(
                right: AppSpacing.screenPadding,
                top: topPadding + 10,
                child: _StatusChip(status: status, onRetry: onRetry, reciting: reciting),
              ),
              Positioned(
                left: AppSpacing.screenPadding + 2,
                right: AppSpacing.screenPadding,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Semantics(
                          header: true,
                          child: AnimatedDefaultTextStyle(
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            style: AppTypography.displayText(
                              fontSize: collapsed ? 20 : 27,
                              color: AppColors.textOnPhoto,
                              height: 1.15,
                            ),
                            child: const Text('Rattil'),
                          ),
                        ),
                        if (reciting) ...[
                          const SizedBox(width: 12),
                          const _RecitingBars(),
                        ],
                      ],
                    ),
                    SmoothSize(duration: duration, alignment: Alignment.topLeft, child: line),
                  ],
                ),
              ),
              Positioned(left: 0, right: 0, bottom: 0, child: _HeaderRule(reciting: reciting)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The gold hairline under the header. It breathes slowly while nothing is
/// playing; it never pretends to be a progress bar.
class _HeaderRule extends StatefulWidget {
  final bool reciting;
  const _HeaderRule({required this.reciting});

  @override
  State<_HeaderRule> createState() => _HeaderRuleState();
}

class _HeaderRuleState extends State<_HeaderRule> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reciting) _breath.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_HeaderRule old) {
    super.didUpdateWidget(old);
    if (widget.reciting) {
      _breath.stop();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (widget.reciting) {
      return Container(
        height: 2,
        decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.22)),
      );
    }
    final line = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.gold.withValues(alpha: 0),
            AppColors.gold,
            AppColors.gold.withValues(alpha: 0),
          ],
        ),
      ),
      child: const SizedBox(height: 1, width: double.infinity),
    );
    if (reduce) return Opacity(opacity: 0.5, child: line);
    return AnimatedBuilder(
      animation: _breath,
      builder: (context, child) => Opacity(
        opacity: 0.30 + 0.45 * Curves.easeInOut.transform(_breath.value),
        child: child,
      ),
      child: line,
    );
  }
}

/// Four gold bars beside the wordmark while a Qari is reciting.
class _RecitingBars extends StatefulWidget {
  const _RecitingBars();

  @override
  State<_RecitingBars> createState() => _RecitingBarsState();
}

class _RecitingBarsState extends State<_RecitingBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: 'Reciting',
      excludeSemantics: true,
      child: SizedBox(
        height: 16,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              AnimatedBuilder(
                animation: _c,
                builder: (context, child) {
                  final phase = (_c.value + i * 0.18) % 1.0;
                  final scale = reduce ? 0.7 : 0.28 + 0.72 * Curves.easeInOut.transform(phase);
                  return SizedBox(height: 16 * scale, child: child);
                },
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: AppColors.gold,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final _LibraryStatus status;
  final VoidCallback onRetry;
  final bool reciting;
  const _StatusChip({required this.status, required this.onRetry, this.reciting = false});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (Color dot, String label) = switch (status) {
      _LibraryStatus.loading => (AppColors.textOnPhotoSecondary, 'Loading reciters'),
      _LibraryStatus.ready => (const Color(0xFF7FD6A6), reciting ? 'Reciting' : 'Ready'),
      _LibraryStatus.failed => (const Color(0xFFF2B8A0), 'Offline'),
    };
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.photoScrim.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.textOnPhoto.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: textTheme.labelSmall?.copyWith(color: AppColors.textOnPhoto)),
          if (status == _LibraryStatus.failed) ...[
            const SizedBox(width: 8),
            Text(
              'Retry',
              style: textTheme.labelMedium?.copyWith(
                color: AppColors.textOnPhoto,
                decoration: TextDecoration.underline,
                decorationColor: AppColors.textOnPhoto,
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      liveRegion: true,
      button: status == _LibraryStatus.failed,
      label: status == _LibraryStatus.failed ? 'Reciters could not be reached. Retry' : label,
      excludeSemantics: true,
      child: status == _LibraryStatus.failed
          ? InkWell(onTap: onRetry, borderRadius: BorderRadius.circular(999), child: chip)
          : chip,
    );
  }
}

class _Message extends StatelessWidget {
  final _ChatMessage message;
  final bool reported;
  final VoidCallback? onReport;
  const _Message({required this.message, this.reported = false, this.onReport});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final Widget body;
    if (message.fromUser) {
      body = Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
          child: Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: AppColors.container,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(18),
                bottomRight: Radius.circular(4),
              ),
            ),
            child: Text(message.text, style: textTheme.bodyLarge),
          ),
        ),
      );
    } else {
      // A study note, not a speech bubble: Rattil's words sit on the page.
      body = Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                RosetteBadge(size: 18, fill: AppColors.goldWash),
                const SizedBox(width: 8),
                Text(
                  'Rattil',
                  style: textTheme.labelMedium?.copyWith(color: AppColors.goldInk, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(inWrittenOrder(message.text), style: textTheme.bodyLarge?.copyWith(height: 1.55)),
            if (message.player case final player?) ...[
              const SizedBox(height: 14),
              RecitationCard(player: player),
            ],
            if (message.letters.isNotEmpty) ...[
              const SizedBox(height: 14),
              _LetterAnswer(letters: message.letters),
            ],
            if (message.rule != null) ...[
              const SizedBox(height: 10),
              // The chat gives the short answer; the library has the full
              // explanation and the examples.
              OutlinedButton.icon(
                onPressed: () => context.push(RoutePaths.ruleDetailsPath(message.rule!.id)),
                icon: const Icon(Icons.menu_book_rounded, size: 18),
                label: Text('Read about ${message.rule!.title.split(' (').first}'),
              ),
            ],
            if (message.question != null)
              Transform.translate(
                offset: const Offset(-12, 0),              // its words line up with the answer's
                child: TextButton.icon(
                  onPressed: reported ? null : onReport,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    textStyle: textTheme.bodySmall,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: Icon(reported ? Icons.check_rounded : Icons.flag_outlined, size: 16),
                  label: Text(reported ? 'Reported' : 'Report this answer'),
                ),
              ),
          ],
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduce ? 1 : 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 8), child: child),
      ),
      child: body,
    );
  }
}

/// How the letters asked about are made, and the way to practise them.
class _LetterAnswer extends StatelessWidget {
  final List<String> letters;
  const _LetterAnswer({required this.letters});

  @override
  Widget build(BuildContext context) {
    final two = letters.length == 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (two)
          LetterPairView(pair: letters)
        else
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: LetterPairView(pair: letters)),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => context.push(
              two ? RoutePaths.letterPairPath(letters[0], letters[1]) : RoutePaths.letterStepsPath(letters[0])),
          icon: Icon(two ? Icons.compare_arrows_rounded : Icons.stairs_outlined, size: 18),
          label: Text(two ? 'Hear and say both' : 'Practise ${letters[0]} step by step'),
        ),
      ],
    );
  }
}

// ── The listening card ───────────────────────────────────────────────────────

/// One recitation in the conversation. What it plays is [player]'s, so it goes
/// on when the card is scrolled away and is found again as it was.
class RecitationCard extends StatefulWidget {
  final QariPlayerController player;
  const RecitationCard({super.key, required this.player});

  @override
  State<RecitationCard> createState() => _RecitationCardState();
}

class _RecitationCardState extends State<RecitationCard> {
  QariPlayerController get _player => widget.player;
  RecitationResult get _recitation => _player.recitation!;

  /// The text of each ayah in this surah, from the bundled Quran asset --
  /// so it shows offline, and instantly, while the audio is still loading.
  Map<int, Ayah> _ayahs = const {};
  String _basmala = '';

  @override
  void initState() {
    super.initState();
    _loadText();
  }

  Future<void> _loadText() async {
    final repo = QuranTextRepository.instance;
    final ayahs = await repo.ayahsForSurah(_recitation.surah);
    final basmala = await repo.basmala();
    if (!mounted) return;
    setState(() {
      _ayahs = {for (final a in ayahs) a.number: a};
      _basmala = basmala;
    });
  }

  /// "Ayah 3 of 7" for a whole surah, where the ayah number and the position
  /// in the list are the same thing. For a range they are not -- 285-286
  /// would read "Ayah 285 of 2" -- so the position is given separately.
  String _ayahLabel(int ayah) {
    final clips = _recitation.clips;
    if (clips.length == 1) return 'Ayah $ayah';
    if (clips.first.ayah == 1) return 'Ayah $ayah of ${clips.length}';
    return 'Ayah $ayah · ${_player.index + 1} of ${clips.length}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _player, builder: (context, _) => _card(context));

  Widget _card(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final player = _player;
    final number = player.currentAyah!;
    final last = _recitation.clips.length - 1;
    final ayah = _ayahs[number];
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final times = player.timesLeft;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgRadius,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.goldWash,
                  border: Border.all(color: AppColors.gold, width: 1.2),
                ),
                child: Icon(Icons.graphic_eq_rounded, size: 18, color: AppColors.goldInk),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_recitation.qariName, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.titleSmall),
                    Text(
                      '${_recitation.surahNameEnglish} · ${_ayahLabel(number)}',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (ayah != null) ...[
            const SizedBox(height: 10),
            // The words being recited, so the listener can follow along -- the
            // point of a reference recitation.
            AnimatedSwitcher(
              duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
              child: RattilAyahText(
                key: ValueKey('${_recitation.surah}:$number'),
                arabic: QuranTextRepository.asRecited(_recitation.surah, ayah, _basmala),
                translation: ayah.translation,
              ),
            ),
          ],
          const SizedBox(height: 10),
          // Real playback position through this ayah's recording.
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(value: player.clipProgress, minHeight: 3),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(tooltip: 'Play again', icon: const Icon(Icons.replay_rounded), onPressed: player.replay),
              IconButton(
                tooltip: 'Previous ayah',
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: player.index > 0 ? player.previous : null,
              ),
              const SizedBox(width: 6),
              // FLOW-RATTIL 05 [Frontend]: Player Qari ki tilawat chalata hai.
              IconButton.filled(
                tooltip: player.loading ? 'Loading' : (player.playing ? 'Pause' : 'Play'),
                onPressed: player.toggle,
                iconSize: 30,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textOnPrimary,
                  fixedSize: const Size(56, 56),
                ),
                icon: player.loading
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.textOnPrimary),
                      )
                    : Icon(player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Next ayah',
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: player.index < last ? player.next : null,
              ),
              const SizedBox(width: 48),
            ],
          ),
          if (player.error case final error?) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: Text(error, style: textTheme.bodySmall?.copyWith(color: AppColors.error)),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (mode, label) in const [
                (AfterClip.stop, 'Once'),
                (AfterClip.continueOn, 'Continue'),
                (AfterClip.repeatOne, 'Repeat ayah'),
              ])
                _Toggle(
                  label: times != null && player.afterClip == mode ? '$label · $times left' : label,
                  selected: player.afterClip == mode,
                  onTap: () => player.setAfterClip(mode),
                ),
              const SizedBox(width: 4),
              for (final s in QariSpeed.values)
                _Toggle(label: s.label, selected: player.speed == s, onTap: () => player.setSpeed(s)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Toggle({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySurface : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? AppColors.primary : AppColors.border),
          ),
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: selected ? AppColors.onPrimarySurface : AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

// ── Prompts and composer ─────────────────────────────────────────────────────

/// Rattil before anything was asked: three ways in. The Qari recites, and
/// what is typed below goes to him; the Ustad and the Mumtahin have pages of
/// their own.
class _RestingLead extends StatelessWidget {
  final List<Qari> qaris;
  final Qari? selected;
  final ValueChanged<Qari> onQari;
  final ValueChanged<String> onPick;
  const _RestingLead({required this.qaris, required this.selected, required this.onQari, required this.onPick});

  static const _surahs = ['Al-Fatihah', 'Ayat al-Kursi', 'Ya-Sin'];
  static const _questions = ['What is Ghunnah?', 'What should I practise next?'];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final q = selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text('Who do you want to sit with?', style: textTheme.headlineMedium)),
        const SizedBox(height: AppSpacing.md),
        _CompanionCard(
          title: 'Qari',
          subtitle: 'Recites for you, or answers a question about Tajweed',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final qari in qaris)
                    Expanded(child: _QariChoice(qari: qari, selected: qari.qariId == q?.qariId, onTap: () => onQari(qari))),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                q == null ? 'What would you like to hear?' : 'What should ${RattilRequestParser.shortName(q)} recite?',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final s in _surahs) _PromptChip(label: s, onTap: () => onPick(s))],
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => context.push(RoutePaths.followPath(qariId: q?.qariId)),
                style: ActionStyles.listen,
                icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                label: const Text('Recite after him, word by word'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _CompanionCard(
                  title: 'Ustad',
                  subtitle: 'Practises the words you got wrong',
                  icon: Icons.school_outlined,
                  onTap: () => context.push(RoutePaths.teacher),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _CompanionCard(
                  title: 'Mumtahin',
                  subtitle: 'Tests what you know by heart',
                  icon: Icons.fact_check_outlined,
                  onTap: () => context.push(RoutePaths.examinerPath(qariId: q?.qariId)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _CompanionCard(
          title: 'Two letters, side by side',
          subtitle: 'See and hear what sets them apart',
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (a, b) in similarLetters.take(5))
                  _PairChip(first: a, second: b, onTap: () => context.push(RoutePaths.letterPairPath(a, b))),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final p in _questions) _PromptChip(label: p, onTap: () => onPick(p))],
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}

/// One of the three on Rattil's first page.
class _CompanionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData? icon;
  final VoidCallback? onTap;
  final Widget? child;
  const _CompanionCard({required this.title, required this.subtitle, this.icon, this.onTap, this.child});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppColors.primarySurface, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(icon, size: 22, color: AppColors.onPrimarySurface),
          ),
          const SizedBox(height: 12),
        ],
        Text(title, style: textTheme.titleLarge),
        const SizedBox(height: 2),
        Text(subtitle, style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary, height: 1.4)),
      ],
    );
    return Semantics(
      button: onTap != null,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: AppRadii.lgRadius, side: BorderSide(color: AppColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child == null
                ? heading
                : SizedBox(
                    width: double.infinity,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, child!]),
                  ),
          ),
        ),
      ),
    );
  }
}

class _QariChoice extends StatelessWidget {
  final Qari qari;
  final bool selected;
  final VoidCallback onTap;
  const _QariChoice({required this.qari, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Reciter ${qari.nameEnglish}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadii.mdRadius,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              QariPortrait(qari: qari, size: 68, selected: selected),
              const SizedBox(height: 8),
              Text(
                RattilRequestParser.shortName(qari),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(color: selected ? AppColors.primary : AppColors.textPrimary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Who will recite, said plainly, one row above the place you type. Always
/// readable, never loud; the three reciters open in a sheet when tapped.
class _ReciterRow extends StatelessWidget {
  final Qari? qari;
  final int totalSurahs;
  final VoidCallback onTap;
  const _ReciterRow({required this.qari, required this.totalSurahs, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final q = qari;
    final name = q == null ? 'a reciter' : RattilRequestParser.shortName(q);
    final coverage = q == null
        ? ''
        : (q.availableSurahs.length >= totalSurahs ? 'Whole Quran' : '${q.availableSurahs.length} surahs');
    return Semantics(
      button: true,
      label: 'Reciter: $name, $coverage. Choose another.',
      excludeSemantics: true,
      child: Material(
        color: AppColors.background,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
            child: Row(
              children: [
                if (q != null)
                  QariPortrait(qari: q, size: 32)
                else
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: AppColors.goldWash, shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Text(
                      '؟',
                      textDirection: TextDirection.rtl,
                      style: AppTypography.arabicWord(fontSize: 13, color: AppColors.goldInk),
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                      children: [
                        const TextSpan(text: 'Reciting with '),
                        TextSpan(
                          text: name,
                          style: textTheme.bodySmall?.copyWith(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                        ),
                        if (coverage.isNotEmpty) TextSpan(text: ' · $coverage'),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The three reciters, each with their name as it is written and how much of
/// the Quran they have here.
class _ReciterSheet extends StatelessWidget {
  final List<Qari> qaris;
  final Qari? selected;
  final int totalSurahs;
  const _ReciterSheet({required this.qaris, required this.selected, required this.totalSurahs});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Used for everything you ask next.', style: textTheme.bodySmall),
        const SizedBox(height: AppSpacing.md),
        for (final q in qaris) ...[
          Builder(
            builder: (context) {
              final isSelected = q.qariId == selected?.qariId;
              final coverage =
                  q.availableSurahs.length >= totalSurahs ? 'Whole Quran' : '${q.availableSurahs.length} surahs';
              return Semantics(
                button: true,
                selected: isSelected,
                label: 'Reciter ${q.nameEnglish}, $coverage',
                excludeSemantics: true,
                child: Material(
                  color: isSelected ? AppColors.primarySurface : AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadii.lgRadius,
                    side: BorderSide(color: isSelected ? AppColors.primary : AppColors.border),
                  ),
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(q),
                    borderRadius: AppRadii.lgRadius,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      child: Row(
                        children: [
                          QariPortrait(qari: q, size: 48),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 84,
                            child: Text(
                              q.nameArabic,
                              textDirection: TextDirection.rtl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.arabicWord(fontSize: 19, color: AppColors.goldInk),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(RattilRequestParser.shortName(q), style: textTheme.titleSmall),
                                const SizedBox(height: 2),
                                Text(coverage, style: textTheme.bodySmall),
                              ],
                            ),
                          ),
                          if (isSelected) Icon(Icons.check_rounded, size: 20, color: AppColors.primary),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _PromptStrip extends StatelessWidget {
  final ValueChanged<String> onPick;
  const _PromptStrip({required this.onPick});

  @override
  Widget build(BuildContext context) {
    final prompts = [for (final (_, p) in _promptGroups) ...p];
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 4, AppSpacing.screenPadding, 4),
        itemCount: prompts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => _PromptChip(label: prompts[i], onTap: () => onPick(prompts[i])),
      ),
    );
  }
}

class _PairChip extends StatelessWidget {
  final String first;
  final String second;
  final VoidCallback onTap;
  const _PairChip({required this.first, required this.second, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${letterNames[first]} and ${letterNames[second]}',
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: StadiumBorder(side: BorderSide(color: AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46, minWidth: 56),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                '$first   $second',
                textDirection: TextDirection.rtl,
                style: AppTypography.arabicWord(fontSize: 21, color: AppColors.goldInk, weight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _PromptChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: StadiumBorder(side: BorderSide(color: AppColors.border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13.5)),
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSend;
  const _Composer({required this.controller, required this.onSend});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding - 4, 10, AppSpacing.screenPadding - 4, 10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 4, 5, 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: AppColors.borderStrong.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  onSubmitted: (_) => onSend(),
                  textInputAction: TextInputAction.send,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: 'Ask for a surah, a reciter or a rule',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: onSend,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textOnPrimary,
                  fixedSize: const Size(46, 46),
                ),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

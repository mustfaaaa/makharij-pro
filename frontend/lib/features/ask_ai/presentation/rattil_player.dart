import '../../../models/after_clip.dart';
import '../../../services/rattil_request_parser.dart';
import '../../../shared/audio/qari_player_controller.dart';

/// Carries out typed commands (FR-18) on [player] and says, in a sentence for
/// the chat, what changed. [times] is how often it is to be heard ("3 times").
///
/// Order matters when several arrive together ("slower and repeat"): speed and
/// mode are set first, so the replay or next ayah that follows is heard with
/// them. A pause overrides everything else in the same message.
Future<String> carryOut(QariPlayerController player, Set<RattilCommand> commands, {int? times}) async {
  if (commands.contains(RattilCommand.pause)) {
    final wasOn = player.playing || player.loading;
    await player.pause();
    return wasOn ? 'Paused.' : 'Nothing is playing.';
  }
  final said = <String>[];
  if (commands.contains(RattilCommand.slower)) {
    said.add(player.speed == QariSpeed.slow ? 'Already at the slower speed.' : 'Slowed down.');
    await player.setSpeed(QariSpeed.slow);
  } else if (commands.contains(RattilCommand.normalSpeed)) {
    said.add(player.speed == QariSpeed.normal ? 'Already at normal speed.' : 'Back to normal speed.');
    await player.setSpeed(QariSpeed.normal);
  }

  if (times != null) {
    player.repeatFor(times);
    said.add('This ayah, $times times.');
  } else if (commands.contains(RattilCommand.once)) {
    player.setAfterClip(AfterClip.stop);
    said.add('It will not repeat.');
  } else if (commands.contains(RattilCommand.loop)) {
    player.setAfterClip(AfterClip.repeatOne);
    said.add('Repeating this ayah.');
  } else if (commands.contains(RattilCommand.playOn)) {
    player.setAfterClip(AfterClip.continueOn);
    said.add('Continuing through the passage.');
  }

  final last = (player.recitation?.clips.length ?? 1) - 1;
  if (commands.contains(RattilCommand.next)) {
    if (player.index >= last) return [...said, 'That was the last ayah here.'].join(' ');
    await player.next();
    said.add('Ayah ${player.currentAyah}.');
  } else if (commands.contains(RattilCommand.previous)) {
    if (player.index == 0) return [...said, 'That is the first ayah here.'].join(' ');
    await player.previous();
    said.add('Ayah ${player.currentAyah}.');
  } else if (commands.contains(RattilCommand.replay)) {
    await player.replay();
    if (times == null) said.add('Playing it again.');
  } else if (commands.contains(RattilCommand.resume) ||
      commands.contains(RattilCommand.loop) ||
      commands.contains(RattilCommand.playOn)) {
    // Asking for a loop or to play on, with nothing playing, means "play it".
    if (!player.playing && !player.loading) {
      await player.toggle();
      said.add('Playing.');
    } else if (said.isEmpty) {
      said.add('It is playing.');
    }
  }
  if (player.error case final error?) return error;
  return said.isEmpty ? 'Okay.' : said.join(' ');
}

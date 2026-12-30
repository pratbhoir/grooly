import 'models.dart';

/// What to keep on the phone once the server has answered with [answer], when [before] was
/// kept until now. Empty when neither is worth keeping.
Map<String, dynamic> keptLyrics(Map<String, dynamic> answer, Map<String, dynamic> before) {
  // Words, or the news that there are none to have.
  if (Lyrics.of(answer) != null || answer['music'] == true) return answer;
  // The server no longer has the song, so it says nothing about its words.
  if (answer.isEmpty) return before;
  final old = Lyrics.of(before);
  if (before['music'] == true || old != null && before['v'] == 2) return before;
  // Older copies can be a website's advert: a line or two, without times.
  return old != null && (old.synced || old.lines.length >= 4) ? before : const {};
}

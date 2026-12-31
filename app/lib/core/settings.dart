import 'package:flutter/foundation.dart';

import 'disk.dart';
import 'quality.dart';

@immutable
class Settings {
  const Settings({this.wifiOnly = true, this.limitGb = 10, this.saveLyrics = true, this.letters = false, this.history = true, this.lyricSize = 27, this.recent = const [], this.hidden = const [], this.fade = false, this.fadeSeconds = 6, this.even = true, this.skip = false, this.apart = true, this.heartTip = false, this.wifi = Quality.original, this.mobile = Quality.normal, this.keep = Quality.original});
  final bool wifiOnly, saveLyrics;

  /// Whether Punjabi, Hindi and Gujarati lyrics are written in English letters.
  final bool letters;

  /// Whether songs are added to the list of what was played.
  final bool history;

  /// Size of the words on the lyrics page.
  final int lyricSize;

  /// Folders of the phone's own music that are left out.
  final List<String> hidden;

  /// Whether one song fades into the next. Otherwise they follow without a gap.
  final bool fade;

  final int fadeSeconds;

  /// Whether quiet and loud recordings play at the same level.
  final bool even;

  /// Whether silence at the start and end of songs is left out.
  final bool skip;

  /// Whether shuffling keeps songs of one artist apart.
  final bool apart;

  /// Whether the player has mentioned tapping the cover twice.
  final bool heartTip;

  /// What is streamed on Wi-Fi, on mobile data, and what new downloads are.
  final Quality wifi;
  final Quality mobile;
  final Quality keep;

  /// Download storage limit. Zero means no limit.
  final int limitGb;

  /// Recent searches, newest first.
  final List<String> recent;

  Settings copyWith({bool? wifiOnly, int? limitGb, bool? saveLyrics, bool? letters, bool? history, int? lyricSize, List<String>? recent, List<String>? hidden, bool? fade, int? fadeSeconds, bool? even, bool? skip, bool? apart, bool? heartTip, Quality? wifi, Quality? mobile, Quality? keep}) => Settings(
        wifiOnly: wifiOnly ?? this.wifiOnly,
        limitGb: limitGb ?? this.limitGb,
        saveLyrics: saveLyrics ?? this.saveLyrics,
        letters: letters ?? this.letters,
        history: history ?? this.history,
        lyricSize: lyricSize ?? this.lyricSize,
        recent: recent ?? this.recent,
        hidden: hidden ?? this.hidden,
        fade: fade ?? this.fade,
        fadeSeconds: fadeSeconds ?? this.fadeSeconds,
        even: even ?? this.even,
        skip: skip ?? this.skip,
        apart: apart ?? this.apart,
        heartTip: heartTip ?? this.heartTip,
        wifi: wifi ?? this.wifi,
        mobile: mobile ?? this.mobile,
        keep: keep ?? this.keep,
      );

  Map<String, dynamic> toJson() => {
        'wifiOnly': wifiOnly,
        'limitGb': limitGb,
        'saveLyrics': saveLyrics,
        'letters': letters,
        'history': history,
        'lyricSize': lyricSize,
        'recent': recent,
        'hidden': hidden,
        'fade': fade,
        'fadeSeconds': fadeSeconds,
        'even': even,
        'skip': skip,
        'apart': apart,
        'heartTip': heartTip,
        'wifi': wifi.name,
        'mobile': mobile.name,
        'keep': keep.name,
      };

  factory Settings.of(Object? j) => j is! Map
      ? const Settings()
      : Settings(
          wifiOnly: j['wifiOnly'] != false,
          limitGb: j['limitGb'] is int ? j['limitGb'] as int : 10,
          saveLyrics: j['saveLyrics'] != false,
          letters: j['letters'] == true,
          history: j['history'] != false,
          lyricSize: j['lyricSize'] is int ? j['lyricSize'] as int : 27,
          hidden: j['hidden'] is List ? [for (final e in j['hidden'] as List) '$e'] : const [],
          fade: j['fade'] == true,
          fadeSeconds: j['fadeSeconds'] is int ? (j['fadeSeconds'] as int).clamp(1, 12) : 6,
          even: j['even'] != false,
          skip: j['skip'] == true,
          apart: j['apart'] != false,
          heartTip: j['heartTip'] == true,
          wifi: Quality.of(j['wifi'], Quality.original),
          mobile: Quality.of(j['mobile'], Quality.normal),
          keep: Quality.of(j['keep'], Quality.original),
          recent: j['recent'] is List ? [for (final e in j['recent'] as List) '$e'] : const [],
        );
}

class SettingsStore extends ValueNotifier<Settings> {
  SettingsStore(this._disk, super.value);
  final Disk _disk;

  static Future<SettingsStore> open(Disk disk) async => SettingsStore(disk, Settings.of(await disk.read('settings.json')));

  void change(Settings Function(Settings) f) {
    value = f(value);
    _disk.write('settings.json', value.toJson()).ignore();
  }

  void remember(String q) {
    final t = q.trim();
    if (t.length < 2) return;
    change((s) => s.copyWith(
          recent: [t, ...s.recent.where((e) => e.toLowerCase() != t.toLowerCase())].take(8).toList(),
        ));
  }
}

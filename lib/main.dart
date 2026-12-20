import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart'
    show readMetadata;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query_pluse/on_audio_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// وضعیت سراسری برنامه (آهنگ فعلی، تاریخچه، علاقه‌مندی‌ها، پخش)
final MioState mio = MioState();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await mio.loadPrefs();
  runApp(const MioApp());
}

/// ---------------------------------------------------------------------------
/// پالت رنگی
/// ---------------------------------------------------------------------------
class MioColors {
  static const yellow = Color(0xFFFEE594); // #FEE594
  static const dark = Color(0xFF484028); // #484028
  static const orange = Color(0xFFFEA170); // #FEA170
  static const red = Color(0xFFC35F4C); // #C35F4C
  static const white = Color(0xFFFFFFFF); // #FFFFFF
  static const cream = Color(0xFFFCF6DD);
}

const coverColors = [
  MioColors.yellow,
  MioColors.orange,
  MioColors.red,
  MioColors.dark,
];
const coverIcons = [
  MioColors.orange,
  MioColors.white,
  MioColors.yellow,
  MioColors.yellow,
];
const onCoverText = [
  MioColors.dark,
  MioColors.dark,
  MioColors.white,
  MioColors.yellow,
];

class MioApp extends StatelessWidget {
  const MioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MIO',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: MioColors.cream,
        colorScheme: const ColorScheme.light(
          primary: MioColors.dark,
          onPrimary: MioColors.yellow,
          secondary: MioColors.orange,
          tertiary: MioColors.red,
          surface: MioColors.white,
          onSurface: MioColors.dark,
        ),
        textTheme: const TextTheme(
          headlineLarge: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w900,
              color: MioColors.dark,
              height: 1.2),
          titleLarge: TextStyle(
              fontSize: 22, fontWeight: FontWeight.w800, color: MioColors.dark),
          bodyMedium: TextStyle(fontSize: 14, color: MioColors.dark),
        ),
      ),
      home: const WelcomeScreen(),
    );
  }
}

/// ---------------------------------------------------------------------------
/// مدل آهنگ
/// ---------------------------------------------------------------------------
class Song {
  /// شناسه‌ی آهنگ در MediaStore (برای نمونه‌ها منفی است)
  final int id;
  final String title;
  final String artist;
  final Duration duration;

  /// آدرس فایل روی گوشی؛ برای آهنگ‌های نمونه null است
  final String? uri;

  const Song(this.title, this.artist, this.duration, {this.id = 0, this.uri});

  /// مسیر فایل روی دیسک (فقط برای آهنگ‌هایی که آدرس file:// دارند، مثل ویندوز)
  String? get filePath {
    final u = uri;
    if (u == null || !u.startsWith('file:')) return null;
    return Uri.parse(u).toFilePath();
  }
}

/// آهنگ‌های نمونه (فقط وقتی روی اندروید نیستی یا آهنگی در دسترس نیست)
const demoSongs = [
  Song('The Flamingo Story', 'Erik Osborne', Duration(minutes: 3, seconds: 24),
      id: -1),
  Song('Midnight Vinyl', 'Lena Hart', Duration(minutes: 4, seconds: 5), id: -2),
  Song('Golden Hour', 'Sam Rivera', Duration(minutes: 2, seconds: 58), id: -3),
  Song('Paper Moon', 'Lena Hart', Duration(minutes: 3, seconds: 41), id: -4),
  Song('Velvet Rain', 'Erik Osborne', Duration(minutes: 3, seconds: 12),
      id: -5),
  Song('Sunday Static', 'Nora Vance', Duration(minutes: 2, seconds: 47),
      id: -6),
  Song('Amber Roads', 'Sam Rivera', Duration(minutes: 4, seconds: 20), id: -7),
  Song('Low Tide Lullaby', 'Nora Vance', Duration(minutes: 3, seconds: 55),
      id: -8),
  Song('Neon Saxophone', 'Milo Park', Duration(minutes: 3, seconds: 30),
      id: -9),
  Song('Cassette Dreams', 'Milo Park', Duration(minutes: 2, seconds: 36),
      id: -10),
];

enum LibraryStatus { demo, ready, denied, empty, error }

List<Song> songs = demoSongs;
List<String> artists = _artistsOf(demoSongs);
LibraryStatus libraryStatus = LibraryStatus.demo;

List<String> _artistsOf(List<Song> l) {
  final a = l.map((s) => s.artist).toSet().toList();
  a.sort((x, y) => x.toLowerCase().compareTo(y.toLowerCase()));
  return a;
}

String fmt(Duration d) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// ---------------------------------------------------------------------------
/// کاور آهنگ‌ها (با کش، تا با هر بازسازی UI دوباره خوانده نشود)
/// ---------------------------------------------------------------------------
final OnAudioQuery _audioQuery = OnAudioQuery();
final Map<int, Uint8List?> _artDone = {};
final Map<int, Future<Uint8List?>> _artPending = {};

bool get _onWindows =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
bool get _onAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<Uint8List?> loadArtwork(Song s) {
  final id = s.id;
  return _artPending.putIfAbsent(id, () async {
    try {
      Uint8List? b;
      if (_onWindows) {
        // روی ویندوز کاور از تگ داخل خود فایل خوانده می‌شود
        final p = s.filePath;
        if (p != null) {
          final md = await readMetadata(File(p), getImage: true);
          if (md.pictures.isNotEmpty) b = md.pictures.first.bytes;
        }
      } else {
        b = await _audioQuery.queryArtwork(id, ArtworkType.AUDIO, size: 400);
      }
      _artDone[id] = b;
      if (_artDone.length > 400) {
        final old = _artDone.keys.first;
        _artDone.remove(old);
        _artPending.remove(old);
      }
      return b;
    } catch (_) {
      _artDone[id] = null;
      return null;
    }
  });
}

/// ---------------------------------------------------------------------------
/// مدیریت وضعیت
/// ---------------------------------------------------------------------------
class MioState extends ChangeNotifier {
  int current = 0;
  bool playing = false;
  int tab = 0; // 0 Home, 1 Player, 2 Search, 3 People
  String? error;

  /// موقعیت پخش؛ جدا از بقیه‌ی وضعیت تا فقط ویجت‌های کوچک بازسازی شوند
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  /// آخرین آهنگ‌های پخش‌شده (ایندکس در songs، جدیدترین اول)
  final List<int> history = [];

  /// آهنگ‌های موردعلاقه (ایندکس در songs)
  final Set<int> favorites = {};

  List<int> _savedHistory = [];
  List<int> _savedFavs = [];
  Timer? _timer;
  SharedPreferences? _prefs;
  AudioPlayer? _player;
  int _loaded = -1;
  int _token = 0;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  /// مدت واقعی آهنگ‌هایی که تگ مدت نداشتند (از خود پلیر گرفته می‌شود)
  final Map<int, Duration> _realDur = {};

  Song get song => songs[current];
  bool get _real => song.uri != null;
  Duration get elapsed => position.value;
  Duration get total => _realDur[song.id] ?? song.duration;

  double get progress {
    final t = total.inMilliseconds;
    if (t <= 0) return 0;
    return (position.value.inMilliseconds / t).clamp(0.0, 1.0);
  }

  // ----------------------------- ذخیره‌سازی --------------------------------

  Future<void> loadPrefs() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _savedHistory = (_prefs!.getStringList('historyIds') ?? [])
          .map(int.tryParse)
          .whereType<int>()
          .toList();
      _savedFavs = (_prefs!.getStringList('favoriteIds') ?? [])
          .map(int.tryParse)
          .whereType<int>()
          .toList();
    } catch (_) {}
    applySaved();
  }

  /// شناسه‌های ذخیره‌شده را به ایندکس آهنگ‌های فعلی تبدیل می‌کند
  void applySaved() {
    final idx = {for (var i = 0; i < songs.length; i++) songs[i].id: i};
    history
      ..clear()
      ..addAll(_savedHistory.map((id) => idx[id]).whereType<int>());
    favorites
      ..clear()
      ..addAll(_savedFavs.map((id) => idx[id]).whereType<int>());
    current = history.isNotEmpty ? history.first : 0;
    position.value = Duration.zero;
    _loaded = -1;
  }

  void _save() {
    _savedHistory = history.map((i) => songs[i].id).toList();
    _savedFavs = favorites.map((i) => songs[i].id).toList();
    _prefs?.setStringList(
        'historyIds', _savedHistory.map((e) => '$e').toList());
    _prefs?.setStringList(
        'favoriteIds', _savedFavs.map((e) => '$e').toList());
  }

  // ------------------------- خواندن آهنگ‌های گوشی ---------------------------

  Future<void> loadLibrary() async {
    if (_onWindows) {
      await _loadWindowsLibrary();
      return;
    }
    if (!_onAndroid) {
      libraryStatus = LibraryStatus.demo;
      return;
    }
    try {
      var ok = await _audioQuery.permissionsStatus();
      if (!ok) ok = await _audioQuery.permissionsRequest();
      if (!ok) {
        libraryStatus = LibraryStatus.denied;
        return;
      }
      final raw = await _audioQuery.querySongs();
      final list = <Song>[];
      for (final m in raw) {
        final String? u = m.uri;
        final int? d = m.duration;
        final String? t = m.title;
        final String? a = m.artist;
        final int dur = d ?? 0;
        // آهنگ‌های کوتاه‌تر از ۳۰ ثانیه (زنگ، اعلان و ...) نادیده گرفته می‌شوند
        if (u == null || dur < 30000) continue;
        final artist = (a == null || a.isEmpty || a == '<unknown>')
            ? 'Unknown artist'
            : a;
        list.add(Song(t ?? 'Unknown', artist, Duration(milliseconds: dur),
            id: m.id, uri: u));
      }
      list.sort(
          (x, y) => x.title.toLowerCase().compareTo(y.title.toLowerCase()));
      if (list.isEmpty) {
        libraryStatus = LibraryStatus.empty;
        return;
      }
      await _stopPlayback();
      songs = list;
      artists = _artistsOf(list);
      libraryStatus = LibraryStatus.ready;
      applySaved();
      notifyListeners();
    } catch (_) {
      libraryStatus = LibraryStatus.error;
    }
  }

  // ---------------------- خواندن آهنگ‌های ویندوز ----------------------------

  static const _audioExts = [
    '.mp3',
    '.flac',
    '.m4a',
    '.aac',
    '.wav',
    '.ogg',
    '.opus',
    '.wma',
  ];

  /// پوشه‌ی Music کاربر (مثلاً C:\Users\awtxa\Music) را با همه زیرپوشه‌ها اسکن می‌کند
  Future<void> _loadWindowsLibrary() async {
    try {
      final home = Platform.environment['USERPROFILE'];
      if (home == null || home.isEmpty) {
        libraryStatus = LibraryStatus.error;
        return;
      }
      final dir = Directory('$home\\Music');
      if (!await dir.exists()) {
        libraryStatus = LibraryStatus.empty;
        return;
      }

      final files = <File>[];
      await for (final e
          in dir.list(recursive: true, followLinks: false).handleError((_) {})) {
        if (e is File) {
          final p = e.path.toLowerCase();
          if (_audioExts.any(p.endsWith)) files.add(e);
        }
      }

      final list = <Song>[];
      for (var i = 0; i < files.length; i += 24) {
        final chunk = files.sublist(i, math.min(i + 24, files.length));
        final res = await Future.wait(chunk.map(_songFromFile));
        list.addAll(res.whereType<Song>());
      }

      list.sort(
          (x, y) => x.title.toLowerCase().compareTo(y.title.toLowerCase()));
      if (list.isEmpty) {
        libraryStatus = LibraryStatus.empty;
        return;
      }
      await _stopPlayback();
      songs = list;
      artists = _artistsOf(list);
      libraryStatus = LibraryStatus.ready;
      applySaved();
      notifyListeners();
    } catch (_) {
      libraryStatus = LibraryStatus.error;
    }
  }

  Future<Song?> _songFromFile(File f) async {
    String? title;
    String? artist;
    Duration? dur;
    try {
      final md = await readMetadata(f, getImage: false);
      title = md.title;
      artist = md.artist;
      dur = md.duration;
    } catch (_) {
      // فایل تگ ندارد؛ از اسم فایل استفاده می‌شود
    }
    final base = f.path.split(RegExp(r'[\\/]')).last;
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    final t = (title == null || title.trim().isEmpty) ? stem : title.trim();
    final a = (artist == null || artist.trim().isEmpty)
        ? 'Unknown artist'
        : artist.trim();
    return Song(t, a, dur ?? Duration.zero,
        id: _stableId(f.path), uri: Uri.file(f.path).toString());
  }

  /// شناسه‌ی پایدار از روی مسیر فایل (تا علاقه‌مندی‌ها بعد از بستن برنامه بمانند)
  int _stableId(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h & 0x7FFFFFFF;
  }

  Future<void> _stopPlayback() async {
    _timer?.cancel();
    playing = false;
    _loaded = -1;
    try {
      await _player?.stop();
    } catch (_) {}
  }

  // ------------------------------- پخش -------------------------------------

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final p = AudioPlayer();
    _player = p;

    p.positionStream.listen((pos) {
      if (!_real || _loaded != current) return;
      position.value = pos;
    });

    p.playerStateStream.listen((st) {
      if (!_real || _loaded != current) return;
      if (st.processingState == ProcessingState.completed) {
        next();
        return;
      }
      // مثلاً وقتی تماس تلفنی یا برنامه‌ی دیگری پخش را قطع می‌کند
      if (st.playing != playing) {
        playing = st.playing;
        final now = DateTime.now();
        if (now.difference(_lastNotify).inMilliseconds > 100) {
          _lastNotify = now;
          notifyListeners();
        }
      }
    });
    return p;
  }

  void _addHistory(int i) {
    history.remove(i);
    history.insert(0, i);
    if (history.length > 10) history.removeRange(10, history.length);
    _save();
  }

  /// پخش شبیه‌سازی‌شده (فقط برای آهنگ‌های نمونه)
  void _sim(bool v) {
    _timer?.cancel();
    playing = v;
    if (v) {
      _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        position.value += const Duration(milliseconds: 500);
        if (position.value >= total) next();
      });
    }
    notifyListeners();
  }

  Future<void> _startCurrent() async {
    final t = ++_token;
    _timer?.cancel();
    error = null;
    playing = true;
    notifyListeners();
    try {
      final p = _ensurePlayer();
      final dur =
          await p.setAudioSource(AudioSource.uri(Uri.parse(song.uri!)));
      if (t != _token) return;
      if (dur != null && dur > Duration.zero) _realDur[song.id] = dur;
      _loaded = current;
      unawaited(p.play());
    } catch (_) {
      if (t != _token) return;
      playing = false;
      error = 'Could not play this file';
      notifyListeners();
    }
  }

  void _resumeOrStart() {
    if (!_real) {
      _sim(true);
      return;
    }
    if (_loaded == current) {
      unawaited(_ensurePlayer().play());
      playing = true;
      notifyListeners();
    } else {
      _startCurrent();
    }
  }

  void play(int i) {
    if (i != current) {
      current = i;
      _loaded = -1;
      position.value = Duration.zero;
      _timer?.cancel();
    }
    _addHistory(current);
    _resumeOrStart();
  }

  void pause() {
    if (_real) {
      _player?.pause();
      playing = false;
      notifyListeners();
    } else {
      _sim(false);
    }
  }

  void toggle() => playing ? pause() : play(current);

  void _goTo(int i) {
    current = (i + songs.length) % songs.length;
    position.value = Duration.zero;
    _loaded = -1;
    _timer?.cancel();
    _addHistory(current);
    _resumeOrStart();
  }

  void next() => _goTo(current + 1);

  void prev() {
    if (position.value > const Duration(seconds: 3)) {
      seekFraction(0);
    } else {
      _goTo(current - 1);
    }
  }

  void seekFraction(double f) {
    final d = total * f.clamp(0.0, 1.0);
    position.value = d;
    if (_real && _loaded == current) _player?.seek(d);
  }

  void toggleFav(int i) {
    if (!favorites.remove(i)) favorites.add(i);
    _save();
    notifyListeners();
  }

  void setTab(int t) {
    tab = t;
    notifyListeners();
  }
}

/// ---------------------------------------------------------------------------
/// موج
/// ---------------------------------------------------------------------------
class WaveClipper extends CustomClipper<Path> {
  final double amplitude;
  final double phase;
  final double waves;
  WaveClipper({this.amplitude = 16, this.phase = 0, this.waves = 2});

  @override
  Path getClip(Size size) {
    final path = Path()..moveTo(0, size.height);
    path.lineTo(0, amplitude);
    for (double x = 0; x <= size.width; x += 2) {
      final y = amplitude +
          amplitude * math.sin((x / size.width) * 2 * math.pi * waves + phase);
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant WaveClipper old) =>
      old.amplitude != amplitude || old.phase != phase || old.waves != waves;
}

class AnimatedWave extends StatefulWidget {
  final Color color;
  final double amplitude;
  final double waves;
  final bool reverse;
  final double offset;
  const AnimatedWave({
    super.key,
    required this.color,
    this.amplitude = 14,
    this.waves = 1.5,
    this.reverse = false,
    this.offset = 0,
  });

  @override
  State<AnimatedWave> createState() => _AnimatedWaveState();
}

class _AnimatedWaveState extends State<AnimatedWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 6))
        ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final t =
            _c.value * 2 * math.pi * (widget.reverse ? -1 : 1) + widget.offset;
        return ClipPath(
          clipper: WaveClipper(
              amplitude: widget.amplitude, phase: t, waves: widget.waves),
          child: Container(color: widget.color),
        );
      },
    );
  }
}

/// ---------------------------------------------------------------------------
/// گرامافون
/// ---------------------------------------------------------------------------
class Vinyl extends StatelessWidget {
  final double size;
  const Vinyl({super.key, required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration:
          const BoxDecoration(color: MioColors.white, shape: BoxShape.circle),
      padding: EdgeInsets.all(size * 0.05),
      child: Container(
        decoration:
            const BoxDecoration(color: MioColors.dark, shape: BoxShape.circle),
        child: Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: size * 0.45,
                height: size * 0.45,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white10, width: 2),
                ),
              ),
              Container(
                width: size * 0.3,
                height: size * 0.3,
                decoration: const BoxDecoration(
                    color: Color(0xFF3A331F), shape: BoxShape.circle),
              ),
              Container(
                width: size * 0.07,
                height: size * 0.07,
                decoration: const BoxDecoration(
                    color: MioColors.yellow, shape: BoxShape.circle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// لوگوی MIO: گرامافون با حرف M روی لیبل نارنجی
class MioLogo extends StatelessWidget {
  final double size;
  final bool withBackground;
  const MioLogo({super.key, this.size = 48, this.withBackground = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _LogoPainter(withBackground)),
    );
  }
}

class _LogoPainter extends CustomPainter {
  final bool withBackground;
  _LogoPainter(this.withBackground);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final c = Offset(s / 2, s / 2);
    final r = s * 0.5 * (withBackground ? 0.72 : 1.0);

    if (withBackground) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(s * 0.22)),
        Paint()..color = MioColors.yellow,
      );
    }
    canvas.drawCircle(c, r, Paint()..color = MioColors.white);
    canvas.drawCircle(c, r * 0.9, Paint()..color = MioColors.dark);

    final groove = Paint()
      ..color = const Color(0xFF5A533E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, r * 0.02);
    canvas.drawCircle(c, r * 0.62, groove);
    canvas.drawCircle(c, r * 0.76, groove);

    canvas.drawCircle(c, r * 0.38, Paint()..color = MioColors.orange);

    const pts = [
      Offset(-0.19, 0.14),
      Offset(-0.19, -0.14),
      Offset(0, 0.04),
      Offset(0.19, -0.14),
      Offset(0.19, 0.14),
    ];
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final p = c + pts[i] * r;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = MioColors.dark
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.07
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) =>
      old.withBackground != withBackground;
}

/// ---------------------------------------------------------------------------
/// ویجت‌های مشترک
/// ---------------------------------------------------------------------------
class SectionTitle extends StatelessWidget {
  final String text;
  final String? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Row(
        children: [
          Expanded(
              child: Text(text, style: Theme.of(context).textTheme.titleLarge)),
          if (trailing != null)
            Text(trailing!,
                style: TextStyle(
                    fontSize: 12,
                    color: MioColors.dark.withValues(alpha: .5))),
        ],
      ),
    );
  }
}

class EmptyBox extends StatelessWidget {
  final IconData icon;
  final String text;
  const EmptyBox({super.key, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      decoration: BoxDecoration(
        color: MioColors.cream,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: MioColors.orange, size: 32),
          const SizedBox(height: 8),
          Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 13, color: MioColors.dark.withValues(alpha: .6))),
        ],
      ),
    );
  }
}

class SongCover extends StatelessWidget {
  final int index;
  final double size;
  final double radius;
  const SongCover(
      {super.key, required this.index, this.size = 48, this.radius = 12});

  @override
  Widget build(BuildContext context) {
    final c = index % coverColors.length;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: coverColors[c],
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(Icons.album_rounded, size: size * 0.6, color: coverIcons[c]),
    );
    if (index >= songs.length || songs[index].uri == null) return fallback;

    final song = songs[index];
    final id = song.id;
    Widget image(Uint8List? bytes) {
      if (bytes == null || bytes.isEmpty) return fallback;
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: (size * 3).round(),
          errorBuilder: (_, __, ___) => fallback,
        ),
      );
    }

    if (_artDone.containsKey(id)) return image(_artDone[id]);
    return FutureBuilder<Uint8List?>(
      future: loadArtwork(song),
      builder: (_, snap) => image(snap.data),
    );
  }
}

class SongTile extends StatelessWidget {
  final int index;
  final VoidCallback? onPlayed;
  const SongTile({super.key, required this.index, this.onPlayed});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mio,
      builder: (context, _) {
        if (index >= songs.length) return const SizedBox.shrink();
        final s = songs[index];
        final isCurrent = mio.current == index;
        final fav = mio.favorites.contains(index);
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            mio.play(index);
            mio.setTab(1);
            onPlayed?.call();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                SongCover(index: index),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: isCurrent
                                  ? MioColors.red
                                  : MioColors.dark)),
                      const SizedBox(height: 2),
                      Text(s.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: Colors.black38)),
                    ],
                  ),
                ),
                if (isCurrent && mio.playing)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Icon(Icons.graphic_eq_rounded,
                        size: 18, color: MioColors.orange),
                  ),
                Text(fmt(s.duration),
                    style: const TextStyle(fontSize: 11, color: Colors.black38)),
                IconButton(
                  onPressed: () => mio.toggleFav(index),
                  icon: Icon(
                    fav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: fav ? MioColors.red : MioColors.dark,
                    size: 22,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ArtistAvatar extends StatelessWidget {
  final String name;
  final int index;
  final double radius;
  const ArtistAvatar(
      {super.key, required this.name, required this.index, this.radius = 28});

  @override
  Widget build(BuildContext context) {
    final c = index % coverColors.length;
    final initials = name
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0])
        .take(2)
        .join();
    return CircleAvatar(
      radius: radius,
      backgroundColor: coverColors[c],
      child: Text(initials,
          style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: radius * 0.7,
              color: onCoverText[c])),
    );
  }
}

/// ---------------------------------------------------------------------------
/// صفحه‌ی خوش‌آمدگویی
/// ---------------------------------------------------------------------------
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _busy = false;

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    await mio.loadLibrary();
    if (!mounted) return;
    setState(() => _busy = false);

    String? message;
    switch (libraryStatus) {
      case LibraryStatus.denied:
        message =
            'MIO needs access to your music to find your songs. Please allow it, then tap Play again. If no dialog appears: Settings > Apps > MIO > Permissions.';
        break;
      case LibraryStatus.empty:
        message =
            'No songs were found. On Windows, put your music in your Music folder.';
        break;
      case LibraryStatus.error:
        message = 'Something went wrong while reading your music.';
        break;
      default:
        break;
    }
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      return;
    }

    mio.play(mio.current);
    mio.setTab(1);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const MioShell()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Scaffold(
      backgroundColor: MioColors.yellow,
      body: Stack(
        children: [
          Positioned(
            top: size.height * 0.1,
            right: -size.width * 0.35,
            child: Vinyl(size: size.width * 1.0),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: size.height * 0.42,
            child: ClipPath(
              clipper: WaveClipper(amplitude: 14, phase: 0.5, waves: 1.5),
              child: Container(height: 40, color: MioColors.white),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: size.height * 0.42 + 40,
            bottom: 0,
            child: Container(color: MioColors.yellow),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(children: [
                    MioLogo(size: 46),
                    SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('MIO',
                            style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1,
                                color: MioColors.dark)),
                        Text('Music app', style: TextStyle(fontSize: 11)),
                      ],
                    ),
                  ]),
                  const Spacer(),
                  Text('Hi,\nWelcome\nto MIO',
                      style: Theme.of(context).textTheme.headlineLarge),
                  const SizedBox(height: 36),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text.rich(TextSpan(
                        text: 'Just tap ',
                        style: TextStyle(fontSize: 13),
                        children: [
                          TextSpan(
                              text: 'Play',
                              style: TextStyle(fontWeight: FontWeight.w800))
                        ],
                      )),
                      GestureDetector(
                        onTap: _start,
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: MioColors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                  color: MioColors.dark.withValues(alpha: .15),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6))
                            ],
                          ),
                          child: _busy
                              ? const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: MioColors.dark),
                                )
                              : const Icon(Icons.play_arrow_rounded,
                                  size: 32, color: MioColors.dark),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// قالب اصلی با نوار ناوبری
/// ---------------------------------------------------------------------------
class MioShell extends StatelessWidget {
  const MioShell({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MioColors.white,
      resizeToAvoidBottomInset: false,
      body: ListenableBuilder(
        listenable: mio,
        builder: (_, __) => Stack(
          fit: StackFit.expand,
          children: [
            IndexedStack(
              index: mio.tab,
              children: const [
                HomePage(),
                PlayerPage(),
                SearchPage(),
                PeoplePage(),
              ],
            ),
            const Positioned(left: 0, right: 0, bottom: 0, child: MioNavBar()),
          ],
        ),
      ),
    );
  }
}

class MioNavBar extends StatelessWidget {
  const MioNavBar({super.key});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return ListenableBuilder(
      listenable: mio,
      builder: (context, _) {
        return SizedBox(
          height: 120 + bottomInset,
          child: Stack(
            children: [
              const Positioned.fill(
                child: AnimatedWave(
                    color: MioColors.dark,
                    amplitude: 12,
                    waves: 1,
                    reverse: true,
                    offset: 1),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 14 + bottomInset,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _item(0, Icons.home_outlined, Icons.home_rounded),
                    _item(1, Icons.music_note_outlined,
                        Icons.music_note_rounded),
                    _item(2, Icons.search_rounded, Icons.search_rounded),
                    _item(3, Icons.people_outline_rounded,
                        Icons.people_rounded),
                    GestureDetector(
                      onTap: mio.toggle,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: const BoxDecoration(
                            color: MioColors.white, shape: BoxShape.circle),
                        child: Icon(
                          mio.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 20,
                          color: MioColors.dark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _item(int i, IconData icon, IconData activeIcon) {
    final sel = mio.tab == i;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => mio.setTab(i),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(sel ? activeIcon : icon,
                color: sel
                    ? MioColors.white
                    : MioColors.yellow.withValues(alpha: .6)),
            const SizedBox(height: 3),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                  color: sel ? MioColors.orange : Colors.transparent,
                  shape: BoxShape.circle),
            ),
          ],
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// Home: آخرین آهنگ‌ها + علاقه‌مندی‌ها
/// ---------------------------------------------------------------------------
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: mio,
        builder: (context, _) {
          final recent = mio.history;
          final favs = mio.favorites.toList().reversed.toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 140),
            children: [
              Text('Hi, welcome back',
                  style: Theme.of(context)
                      .textTheme
                      .headlineLarge
                      ?.copyWith(fontSize: 30)),
              const SizedBox(height: 4),
              Text('Pick up where you left off',
                  style: TextStyle(
                      fontSize: 13,
                      color: MioColors.dark.withValues(alpha: .5))),
              if (libraryStatus == LibraryStatus.demo) ...[
                const SizedBox(height: 16),
                const EmptyBox(
                    icon: Icons.info_outline_rounded,
                    text:
                        'Demo mode: these are sample songs and no sound plays.\nRun MIO on your Android phone to play your own music.'),
              ],
              const SectionTitle('Recently played'),
              if (recent.isEmpty)
                const EmptyBox(
                    icon: Icons.history_rounded,
                    text:
                        "You haven't played anything yet.\nTap a song to start.")
              else
                SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recent.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 14),
                    itemBuilder: (_, k) {
                      final i = recent[k];
                      final s = songs[i];
                      return GestureDetector(
                        onTap: () {
                          mio.play(i);
                          mio.setTab(1);
                        },
                        child: SizedBox(
                          width: 140,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SongCover(index: i, size: 140, radius: 22),
                              const SizedBox(height: 8),
                              Text(s.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14)),
                              Text(s.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.black38)),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              SectionTitle('Favorites',
                  trailing: favs.isEmpty ? null : '${favs.length} songs'),
              if (favs.isEmpty)
                const EmptyBox(
                    icon: Icons.favorite_border_rounded,
                    text:
                        'Tap the heart on any song\nto add it to your favorites.')
              else
                ...favs.map((i) => SongTile(index: i)),
            ],
          );
        },
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// Player
/// ---------------------------------------------------------------------------
class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;
  int _filter = 0;

  final List<double> _bars = List.generate(
      34, (i) => 6 + (math.sin(i * 1.7).abs() * 18) + (i % 5 == 0 ? 6 : 0));

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(vsync: this, duration: const Duration(seconds: 8));
    mio.addListener(_sync);
    _sync();
  }

  void _sync() {
    if (!mounted) return;
    if (mio.playing) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    mio.removeListener(_sync);
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mio,
      builder: (context, _) => Column(
        children: [
          Expanded(child: SafeArea(bottom: false, child: _buildTop(context))),
          _buildBottomPanel(),
        ],
      ),
    );
  }

  Widget _buildTop(BuildContext context) {
    final song = mio.song;
    final fav = mio.favorites.contains(mio.current);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: List.generate(3, (i) {
              const labels = ['BY ALBUM', 'BY PLAYLIST', 'BY ARTIST'];
              final sel = _filter == i;
              return GestureDetector(
                onTap: () => setState(() => _filter = i),
                child: Container(
                  margin: const EdgeInsets.only(right: 18),
                  padding: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    border: Border(
                        bottom: BorderSide(
                            color: sel ? MioColors.orange : Colors.transparent,
                            width: 3)),
                  ),
                  child: Text(labels[i],
                      style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 1,
                          fontWeight: sel ? FontWeight.w800 : FontWeight.w500,
                          color: sel ? MioColors.dark : Colors.black38)),
                ),
              );
            }),
          ),
          const Spacer(),
          SizedBox(
            height: 220,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  right: -60,
                  top: 0,
                  child: RotationTransition(
                      turns: _spin, child: const Vinyl(size: 220)),
                ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                          color: MioColors.dark.withValues(alpha: .2),
                          blurRadius: 24,
                          offset: const Offset(0, 10))
                    ],
                  ),
                  child:
                      SongCover(index: mio.current, size: 210, radius: 18),
                ),
              ],
            ),
          ),
          const Spacer(),
          Row(
            children: [
              const Icon(Icons.shuffle_rounded, color: MioColors.dark, size: 20),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(song.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black38)),
                    if (mio.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(mio.error!,
                            style: const TextStyle(
                                fontSize: 12, color: MioColors.red)),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => mio.toggleFav(mio.current),
                icon: Icon(
                  fav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: fav ? MioColors.red : MioColors.dark,
                  size: 26,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
        ],
      ),
    );
  }

  Widget _buildBottomPanel() {
    return SizedBox(
      height: 270,
      child: Stack(
        children: [
          const Positioned.fill(
            child: AnimatedWave(
                color: MioColors.yellow, amplitude: 14, waves: 1.5),
          ),
          Positioned(
            left: 20,
            right: 20,
            top: 60,
            child: ValueListenableBuilder<Duration>(
              valueListenable: mio.position,
              builder: (_, pos, __) => Row(
                children: [
                  Text(fmt(pos),
                      style: const TextStyle(
                          fontSize: 10, color: MioColors.dark)),
                  const SizedBox(width: 8),
                  Expanded(child: _buildWaveform()),
                  IconButton(
                      onPressed: mio.prev,
                      icon: const Icon(Icons.skip_previous_rounded),
                      color: MioColors.dark),
                  GestureDetector(
                    onTap: mio.toggle,
                    child: Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: MioColors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: MioColors.dark, width: 1.5),
                      ),
                      child: Icon(
                          mio.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: MioColors.dark,
                          size: 28),
                    ),
                  ),
                  IconButton(
                      onPressed: mio.next,
                      icon: const Icon(Icons.skip_next_rounded),
                      color: MioColors.dark),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ویوفرم؛ با لمس هر نقطه، پخش به همان‌جا می‌رود
  Widget _buildWaveform() {
    final p = mio.progress;
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => mio.seekFraction(d.localPosition.dx / c.maxWidth),
        child: SizedBox(
          height: 40,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(_bars.length, (i) {
              final played = i / _bars.length <= p;
              return Container(
                width: 2.5,
                height: _bars[i],
                decoration: BoxDecoration(
                  color: played
                      ? MioColors.dark
                      : MioColors.dark.withValues(alpha: .3),
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// Search
/// ---------------------------------------------------------------------------
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final results = [
      for (var i = 0; i < songs.length; i++)
        if (q.isEmpty ||
            songs[i].title.toLowerCase().contains(q) ||
            songs[i].artist.toLowerCase().contains(q))
          i
    ];
    final bottomPad = 140 + MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Search',
                    style: Theme.of(context)
                        .textTheme
                        .headlineLarge
                        ?.copyWith(fontSize: 30)),
                const SizedBox(height: 16),
                TextField(
                  controller: _controller,
                  cursorColor: MioColors.dark,
                  onChanged: (v) => setState(() => _q = v),
                  style: const TextStyle(
                      color: MioColors.dark, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    hintText: 'Search songs or artists',
                    hintStyle:
                        TextStyle(color: MioColors.dark.withValues(alpha: .4)),
                    filled: true,
                    fillColor: MioColors.cream,
                    prefixIcon:
                        const Icon(Icons.search_rounded, color: MioColors.dark),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded,
                                color: MioColors.dark),
                            onPressed: () {
                              _controller.clear();
                              setState(() => _q = '');
                            },
                          ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide:
                          const BorderSide(color: MioColors.orange, width: 2),
                    ),
                  ),
                ),
                SectionTitle(q.isEmpty ? 'All songs' : 'Results',
                    trailing: '${results.length} songs'),
              ],
            ),
          ),
          Expanded(
            child: results.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: EmptyBox(
                          icon: Icons.search_off_rounded,
                          text: 'No songs found.'),
                    ),
                  )
                : ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(20, 0, 20, bottomPad),
                    itemCount: results.length,
                    itemBuilder: (_, k) => SongTile(index: results[k]),
                  ),
          ),
        ],
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// People: لیست هنرمندان
/// ---------------------------------------------------------------------------
class PeoplePage extends StatelessWidget {
  const PeoplePage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 140),
        itemCount: artists.length + 1,
        itemBuilder: (context, k) {
          if (k == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text('Artists',
                  style: Theme.of(context)
                      .textTheme
                      .headlineLarge
                      ?.copyWith(fontSize: 30)),
            );
          }
          return _artistRow(context, k - 1);
        },
      ),
    );
  }

  Widget _artistRow(BuildContext context, int k) {
    final name = artists[k];
    final count = songs.where((s) => s.artist == name).length;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ArtistPage(name: name)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            ArtistAvatar(name: name, index: k),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 16)),
                  const SizedBox(height: 2),
                  Text('$count songs',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.black38)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: MioColors.dark),
          ],
        ),
      ),
    );
  }
}

class ArtistPage extends StatelessWidget {
  final String name;
  const ArtistPage({super.key, required this.name});

  @override
  Widget build(BuildContext context) {
    final idx = [
      for (var i = 0; i < songs.length; i++)
        if (songs[i].artist == name) i
    ];
    final ai = artists.indexOf(name);
    return Scaffold(
      backgroundColor: MioColors.white,
      appBar: AppBar(
        backgroundColor: MioColors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: MioColors.dark,
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        itemCount: idx.length + 1,
        itemBuilder: (context, k) {
          if (k == 0) {
            return Column(
              children: [
                ArtistAvatar(name: name, index: ai < 0 ? 0 : ai, radius: 48),
                const SizedBox(height: 16),
                Text(name,
                    textAlign: TextAlign.center,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontSize: 26)),
                const SizedBox(height: 4),
                Text('${idx.length} songs',
                    style:
                        const TextStyle(fontSize: 13, color: Colors.black38)),
                const SizedBox(height: 20),
              ],
            );
          }
          return SongTile(
            index: idx[k - 1],
            onPlayed: () => Navigator.of(context).pop(),
          );
        },
      ),
    );
  }
}

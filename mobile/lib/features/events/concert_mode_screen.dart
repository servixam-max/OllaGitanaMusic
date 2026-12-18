import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/stage_theme.dart';
import '../../core/widgets/stage_sheet.dart';
import '../chords/chords_screen.dart';
import '../metronome/metronome_screen.dart';

/// Vista a pantalla completa para usar EN EL ESCENARIO durante un bolo.
///
/// - Muestra el setlist completo en orden, con la canción actual destacada.
/// - Marca las canciones ya tocadas con un toque (para no perderse en directo).
/// - Mantiene la pantalla siempre encendida mientras esté abierta.
/// - Muestra las notas del evento, el lugar y la hora de forma legible.
class ConcertModeScreen extends StatefulWidget {
  final Map<String, dynamic> event;

  const ConcertModeScreen({super.key, required this.event});

  @override
  State<ConcertModeScreen> createState() => _ConcertModeScreenState();
}

class _ConcertModeScreenState extends State<ConcertModeScreen> {
  final ApiClient _api = ApiClient();
  int _currentIndex = 0;
  final Set<int> _played = {};
  bool _fontBig = true;
  List<dynamic>? _chordHistoryCache;

  List<dynamic> get _setlist => (widget.event["setlist"] as List<dynamic>?) ?? [];

  @override
  void initState() {
    super.initState();
    // Pantalla siempre encendida durante todo el concierto
    WakelockPlus.enable();
    // Mantener la pantalla en horizontal-bloqueado no; solo permitir vertical y ocultar barras
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _next() {
    if (_setlist.isEmpty) return;
    setState(() {
      _played.add(_currentIndex);
      if (_currentIndex < _setlist.length - 1) {
        _currentIndex++;
      }
    });
  }

  void _previous() {
    if (_setlist.isEmpty) return;
    setState(() {
      if (_currentIndex > 0) {
        _currentIndex--;
        _played.remove(_currentIndex);
      }
    });
  }

  void _jumpTo(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  String _normalize(String input) {
    const map = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n', 'ç': 'c',
    };
    final lower = input.toLowerCase();
    final buf = StringBuffer();
    for (int i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buf.write(map[ch] ?? ch);
    }
    return buf.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  Future<Map<String, dynamic>?> _fetchSongLyrics(String title, String artist) async {
    final direct = await _api.getLyrics(title, artist);
    if (direct != null) {
      final hasLines = (direct["lines"] as List<dynamic>?)?.isNotEmpty == true;
      final hasPlain = (direct["plain_lyrics"]?.toString().trim().isNotEmpty ?? false);
      if (hasLines || hasPlain) return direct;
    }

    final query = [title, artist].where((s) => s.trim().isNotEmpty).join(" ").trim();
    if (query.isEmpty) return null;
    final results = await _api.searchLyrics(query);
    if (results.isEmpty) return null;

    for (final raw in results) {
      if (raw is Map) {
        final item = Map<String, dynamic>.from(raw);
        final hasLines = (item["lines"] as List<dynamic>?)?.isNotEmpty == true;
        final hasPlain = (item["plain_lyrics"]?.toString().trim().isNotEmpty ?? false);
        if (hasLines || hasPlain) return item;
      }
    }
    final first = results.first;
    return first is Map ? Map<String, dynamic>.from(first) : null;
  }

  void _openQuickLyrics(Map<String, dynamic> song) {
    final title = (song["title"] ?? "").toString().trim();
    final artist = (song["artist"] ?? "").toString().trim();
    final future = _fetchSongLyrics(title, artist);

    showStageSheet(
      context: context,
      title: title.isNotEmpty ? "Letra · $title" : "Letra",
      draggable: true,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (ctx, scrollController) {
        return FutureBuilder<Map<String, dynamic>?>(
          future: future,
          builder: (ctx, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(color: StageTheme.flameOrange),
                    SizedBox(height: 12),
                    Text("Buscando letra...", style: TextStyle(color: StageTheme.textSecondary)),
                  ],
                ),
              );
            }
            final data = snapshot.data;
            if (data == null) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    "No se encontró letra para este tema.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: StageTheme.textMuted, fontSize: 15),
                  ),
                ),
              );
            }
            final lines = (data["lines"] as List<dynamic>?) ?? [];
            final plain = (data["plain_lyrics"] ?? "").toString().trim();
            final textLines = lines.isNotEmpty
                ? lines
                    .whereType<Map>()
                    .map((l) => (l["text"] ?? "").toString().trim())
                    .where((t) => t.isNotEmpty)
                    .toList()
                : plain.split('\n');

            return ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (artist.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      artist,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: StageTheme.amberGold, fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ),
                ...textLines.map(
                  (line) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      line,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: _fontBig ? 21 : 17,
                        height: 1.45,
                        color: StageTheme.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<Map<String, dynamic>> _lookupChords(String title, String artist) async {
    final history = await _api.getChordHistory();
    _chordHistoryCache = history;
    final normTitle = _normalize(title);

    if (normTitle.isNotEmpty) {
      for (final raw in history) {
        if (raw is! Map) continue;
        final filename = (raw["filename"] ?? "").toString();
        final normFile = _normalize(filename);
        if (normFile.isNotEmpty && normFile.contains(normTitle)) {
          return {"match": Map<String, dynamic>.from(raw), "songsterr": const <dynamic>[]};
        }
      }
    }

    final query = [title, artist].where((s) => s.trim().isNotEmpty).join(" ").trim();
    final results = query.isNotEmpty ? await _api.searchChords(query) : <dynamic>[];
    return {"match": null, "songsterr": results};
  }

  void _openQuickChords(Map<String, dynamic> song) {
    final title = (song["title"] ?? "").toString().trim();
    final artist = (song["artist"] ?? "").toString().trim();
    final future = _lookupChords(title, artist);

    showStageSheet(
      context: context,
      title: title.isNotEmpty ? "Acordes · $title" : "Acordes",
      draggable: true,
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      builder: (ctx, scrollController) {
        return FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (ctx, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircularProgressIndicator(color: StageTheme.amberGold),
                    SizedBox(height: 12),
                    Text("Buscando acordes y tonalidad...", style: TextStyle(color: StageTheme.textSecondary)),
                  ],
                ),
              );
            }

            final data = snapshot.data ?? {};
            final match = data["match"] as Map<String, dynamic>?;
            final songsterr = (data["songsterr"] as List<dynamic>?) ?? [];

            if (match != null) {
              final key = (match["estimated_key"] ?? "N/A").toString();
              final transpose = (match["transpose_semitones"] as num?)?.toInt() ?? 0;
              final bpm = (match["bpm"] as num?)?.round();
              final uniqueChords = (match["unique_chords"] as List<dynamic>?) ?? [];
              final displayedKey = (key != "N/A" && transpose != 0) ? transposeChordName(key, transpose) : key;

              return ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: StageTheme.cardDecoration(borderColor: StageTheme.amberGold.withValues(alpha: 0.6)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (match["filename"] ?? title).toString(),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            _chordInfoChip(Icons.music_note, "Tonalidad: $displayedKey", StageTheme.amberGold),
                            _chordInfoChip(
                              Icons.swap_vert_rounded,
                              transpose == 0 ? "Transposición: 0" : "Transposición: ${transpose > 0 ? '+$transpose' : '$transpose'} st",
                              StageTheme.flameOrange,
                            ),
                            if (bpm != null && bpm > 0)
                              _chordInfoChip(Icons.speed_rounded, "$bpm BPM", StageTheme.electricGreen),
                          ],
                        ),
                        if (uniqueChords.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          const Text("Acordes detectados:", style: TextStyle(color: StageTheme.textSecondary, fontSize: 12)),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: uniqueChords.take(12).map((c) {
                              final rawChord = c.toString();
                              final chordName = transpose != 0 ? transposeChordName(rawChord, transpose) : rawChord;
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: StageTheme.background,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: StageTheme.border),
                                ),
                                child: Text(
                                  spellChordForKey(chordName, displayedKey),
                                  style: const TextStyle(color: StageTheme.amberGold, fontWeight: FontWeight.bold),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.piano_rounded),
                      label: const Text("Abrir en Acordes"),
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => ChordsScreen(initialAnalysis: match)),
                        );
                      },
                    ),
                  ),
                ],
              );
            }

            if (songsterr.isEmpty) {
              return ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(24),
                children: [
                  const Text(
                    "No hay análisis local ni resultados en Songsterr para este tema.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: StageTheme.textMuted, fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.piano_rounded),
                    label: const Text("Abrir pantalla de Acordes"),
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ChordsScreen()),
                      );
                    },
                  ),
                ],
              );
            }

            return ListView.builder(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
              itemCount: songsterr.length,
              itemBuilder: (_, idx) {
                final item = songsterr[idx];
                final itemTitle = (item["title"] ?? "Sin título").toString();
                final itemArtist = (item["artist"] ?? "").toString();
                final url = (item["url"] ?? "").toString();
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: const Icon(Icons.open_in_new_rounded, color: StageTheme.amberGold),
                    title: Text(itemTitle, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(
                      itemArtist.isNotEmpty ? "$itemArtist · Songsterr" : "Songsterr",
                      style: const TextStyle(color: StageTheme.textSecondary, fontSize: 12),
                    ),
                    onTap: url.isEmpty
                        ? null
                        : () async {
                            try {
                              await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                            } catch (_) {
                              if (ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(content: Text("No se pudo abrir el enlace de Songsterr")),
                                );
                              }
                            }
                          },
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _chordInfoChip(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)),
        ],
      ),
    );
  }

  void _openQuickMetronome(Map<String, dynamic> song) {
    int bpm = (song["bpm"] as num?)?.round() ?? 0;
    if (bpm <= 0 && _chordHistoryCache != null) {
      final normTitle = _normalize((song["title"] ?? "").toString());
      if (normTitle.isNotEmpty) {
        for (final raw in _chordHistoryCache!) {
          if (raw is Map) {
            final normFile = _normalize((raw["filename"] ?? "").toString());
            if (normFile.contains(normTitle)) {
              final foundBpm = (raw["bpm"] as num?)?.round() ?? 0;
              if (foundBpm > 0) {
                bpm = foundBpm;
                break;
              }
            }
          }
        }
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MetronomeScreen(initialBpm: bpm > 0 ? bpm : 100),
      ),
    );
  }

  Widget _quickActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return Expanded(
      child: OutlinedButton.icon(
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color.withValues(alpha: 0.65)),
          backgroundColor: color.withValues(alpha: 0.08),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          minimumSize: const Size(0, 38),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: onPressed,
      ),
    );
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return "";
    try {
      final dt = DateTime.parse(raw);
      const months = [
        "enero", "febrero", "marzo", "abril", "mayo", "junio",
        "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"
      ];
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      return "${dt.day} de ${months[dt.month - 1]} · ${h}:${m}h";
    } catch (_) {
      return "";
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.event["name"] ?? "Bolo";
    final location = widget.event["location"] ?? "";
    final notes = widget.event["notes"] ?? "";
    final dateStr = _formatDate(widget.event["event_date"]);

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // Cabecera del bolo
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              decoration: const BoxDecoration(
                color: StageTheme.surface,
                border: Border(bottom: BorderSide(color: StageTheme.border)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: StageTheme.amberGold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (dateStr.isNotEmpty || location.isNotEmpty)
                          Text(
                            [dateStr, location].where((s) => s.isNotEmpty).join(" · "),
                            style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (notes.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            notes,
                            style: const TextStyle(fontSize: 12, color: StageTheme.electricGreen),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: StageTheme.textSecondary),
                    tooltip: "Salir del modo concierto",
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),

            // Progreso del bolo
            if (_setlist.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: StageTheme.background,
                child: Row(
                  children: [
                    Text(
                      "${_played.length} de ${_setlist.length} tocadas",
                      style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _setlist.isEmpty ? 0 : _played.length / _setlist.length,
                          minHeight: 6,
                          backgroundColor: StageTheme.border,
                          color: StageTheme.electricGreen,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Setlist grande
            Expanded(
              child: _setlist.isEmpty
                  ? const Center(
                      child: Text(
                        "Este evento no tiene setlist.\nAñade canciones desde la pantalla de Eventos.",
                        textAlign: TextAlign.center,
                        style: TextStyle(color: StageTheme.textMuted, fontSize: 15),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      itemCount: _setlist.length,
                      itemBuilder: (context, index) {
                        final song = _setlist[index];
                        final isCurrent = index == _currentIndex;
                        final isPlayed = _played.contains(index);
                        final title = song["title"] ?? "";
                        final artist = song["artist"] ?? "";
                        final songNotes = song["notes"] ?? "";

                        return GestureDetector(
                          onTap: () => _jumpTo(index),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: isCurrent ? 14 : 10,
                            ),
                            decoration: BoxDecoration(
                              color: isCurrent
                                  ? StageTheme.flameOrange.withValues(alpha: 0.18)
                                  : (isPlayed ? StageTheme.surface.withValues(alpha: 0.5) : StageTheme.surface),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isCurrent
                                    ? StageTheme.flameOrange
                                    : (isPlayed ? StageTheme.electricGreen.withValues(alpha: 0.4) : StageTheme.border),
                                width: isCurrent ? 2 : 1,
                              ),
                              boxShadow: isCurrent ? StageTheme.glowOrange : null,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    // Número de canción
                                    Container(
                                      width: 40,
                                      height: 40,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: isPlayed
                                            ? StageTheme.electricGreen
                                            : (isCurrent ? StageTheme.flameOrange : StageTheme.surfaceElevated),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: isPlayed
                                          ? const Icon(Icons.check, color: Colors.black, size: 22)
                                          : Text(
                                              "${index + 1}",
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                                color: isCurrent ? Colors.white : StageTheme.textSecondary,
                                              ),
                                            ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            style: TextStyle(
                                              fontSize: _fontBig ? (isCurrent ? 20 : 17) : 15,
                                              fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                                              color: isPlayed ? StageTheme.textMuted : Colors.white,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (artist.isNotEmpty)
                                            Text(
                                              artist,
                                              style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          if (songNotes.isNotEmpty)
                                            Text(
                                              songNotes,
                                              style: const TextStyle(fontSize: 11, color: StageTheme.amberGold),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                        ],
                                      ),
                                    ),
                                    // Marcar tocada
                                    IconButton(
                                      icon: Icon(
                                        isPlayed ? Icons.undo : Icons.check_circle_outline,
                                        color: isPlayed ? StageTheme.electricGreen : StageTheme.textMuted,
                                      ),
                                      tooltip: isPlayed ? "Marcar como no tocada" : "Marcar como tocada",
                                      onPressed: () {
                                        setState(() {
                                          if (isPlayed) {
                                            _played.remove(index);
                                          } else {
                                            _played.add(index);
                                            if (index == _currentIndex && index < _setlist.length - 1) {
                                              _currentIndex++;
                                            }
                                          }
                                        });
                                      },
                                    ),
                                  ],
                                ),
                                if (isCurrent) ...[
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      _quickActionButton(
                                        icon: Icons.mic_none_rounded,
                                        label: "Letra",
                                        color: StageTheme.electricGreen,
                                        onPressed: () => _openQuickLyrics(Map<String, dynamic>.from(song as Map)),
                                      ),
                                      const SizedBox(width: 6),
                                      _quickActionButton(
                                        icon: Icons.piano_rounded,
                                        label: "Acordes",
                                        color: StageTheme.amberGold,
                                        onPressed: () => _openQuickChords(Map<String, dynamic>.from(song as Map)),
                                      ),
                                      const SizedBox(width: 6),
                                      _quickActionButton(
                                        icon: Icons.speed_rounded,
                                        label: "Metrónomo",
                                        color: StageTheme.flameOrange,
                                        onPressed: () => _openQuickMetronome(Map<String, dynamic>.from(song as Map)),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),

            // Controles grandes para el escenario
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: const BoxDecoration(
                color: StageTheme.surface,
                border: Border(top: BorderSide(color: StageTheme.border)),
              ),
              child: Row(
                children: [
                  IconButton(
                    iconSize: 34,
                    icon: const Icon(Icons.skip_previous_rounded, color: StageTheme.textSecondary),
                    tooltip: "Canción anterior",
                    onPressed: _previous,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.skip_next_rounded, size: 26),
                      label: const Text("SIGUIENTE", style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: StageTheme.flameOrange,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 56),
                      ),
                      onPressed: _next,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    iconSize: 30,
                    icon: Icon(
                      _fontBig ? Icons.text_fields : Icons.text_decrease,
                      color: StageTheme.amberGold,
                    ),
                    tooltip: _fontBig ? "Letra más pequeña" : "Letra más grande",
                    onPressed: () => setState(() => _fontBig = !_fontBig),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

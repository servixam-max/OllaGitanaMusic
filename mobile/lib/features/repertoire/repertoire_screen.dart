import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/api_client.dart';
import '../../core/notifications/web_notifications.dart';
import '../../core/theme/stage_theme.dart';
import '../../core/widgets/profile_app_bar_button.dart';
import '../../core/widgets/stage_sheet.dart';
import '../stats/stats_screen.dart';

enum _ViewMode { compact, cards, ultraCompact }

class RepertoireScreen extends StatefulWidget {
  const RepertoireScreen({super.key});

  @override
  State<RepertoireScreen> createState() => _RepertoireScreenState();
}

class _RepertoireScreenState extends State<RepertoireScreen> {
  final ApiClient _api = ApiClient();
  final AudioPlayer _previewPlayer = AudioPlayer();

  List<dynamic> _songs = [];
  bool _isLoading = true;
  String _selectedFilter = "todas"; // todas, propuesta, para_ensayar, en_repertorio, descartada
  _ViewMode _viewMode = _ViewMode.compact;
  bool _groupByArtist = false;
  final Set<String> _expandedGroups = <String>{};

  int? _playingPreviewSongId;
  WebSocketReconnect? _wsChannel;
  bool _wsConnected = true;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";
  bool _isSearchExpanded = false;

  static const List<(String, String, IconData)> _filters = [
    ("todas", "Todas", Icons.all_inclusive_rounded),
    ("propuesta", "Propuestas", Icons.thumb_up_alt_rounded),
    ("para_ensayar", "Ensayar", Icons.queue_music_rounded),
    ("en_repertorio", "Repertorio", Icons.library_music_rounded),
    ("descartada", "Descartadas", Icons.thumb_down_alt_rounded),
  ];

  List<dynamic> get _filteredSongs {
    if (_searchQuery.trim().isEmpty) return _songs;
    final q = _searchQuery.toLowerCase();
    return _songs.where((song) {
      final title = (song["title"] ?? "").toString().toLowerCase();
      final artist = (song["artist"] ?? "").toString().toLowerCase();
      return title.contains(q) || artist.contains(q);
    }).toList();
  }

  Map<String, int> get _filterCounts {
    final counts = <String, int>{"todas": _songs.length};
    for (final f in _filters) {
      if (f.$1 != "todas") {
        counts[f.$1] = _songs.where((s) => s["status"] == f.$1).length;
      }
    }
    return counts;
  }

  dynamic get _currentlyPlayingSong {
    if (_playingPreviewSongId == null) return null;
    try {
      return _songs.firstWhere((s) => s["id"] == _playingPreviewSongId);
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadSongs();
    _initWebSocket();

    _previewPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        setState(() => _playingPreviewSongId = null);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _previewPlayer.dispose();
    _wsChannel?.dispose();
    super.dispose();
  }

  void _initWebSocket() {
    _wsChannel = _api.createReconnectingSocket(
      "/ws/repertoire",
      onStatusChange: (connected) {
        if (mounted) setState(() => _wsConnected = connected);
      },
      onMessage: (message) {
        try {
          final event = jsonDecode(message);
          final eventType = event["event"] as String?;
          if (eventType == "song_added" || eventType == "vote_updated" ||
              eventType == "status_changed" || eventType == "song_deleted") {
            _loadSongs(silent: true);
            if (kIsWeb && _api.notifyBand) {
              String? body;
              if (eventType == "song_added") {
                body = "Nuevo tema propuesto";
              } else if (eventType == "vote_updated" || eventType == "status_changed") {
                body = "Cambios en el repertorio";
              } else if (eventType == "song_deleted") {
                body = "Tema eliminado";
              }
              if (body != null) {
                showBandWebNotification("Olla Gitana Music", body);
              }
            }
          }
        } catch (_) {}
      },
    );
  }

  Future<void> _loadSongs({bool silent = false}) async {
    if (!silent) setState(() => _isLoading = true);
    final statusFilter = _selectedFilter == "todas" ? null : _selectedFilter;
    final songs = await _api.getRepertoireSongs(status: statusFilter);
    if (mounted) {
      setState(() {
        _songs = songs;
        _isLoading = false;
      });
    }
  }

  Future<void> _togglePreview(int songId, String? previewUrl) async {
    if (previewUrl == null || previewUrl.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Esta canción no cuenta con snippet de 30s disponible")),
        );
      }
      return;
    }

    if (_playingPreviewSongId == songId) {
      await _previewPlayer.stop();
      if (mounted) setState(() => _playingPreviewSongId = null);
    } else {
      await _previewPlayer.stop();
      if (mounted) setState(() => _playingPreviewSongId = songId);
      try {
        final fullUrl = _api.getFullUrl(previewUrl);
        await _previewPlayer.setUrl(fullUrl);
        await _previewPlayer.play();
      } catch (e) {
        print("[Repertoire] Error reproduciendo preview $songId: $e");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("No se pudo reproducir el preview de audio")),
          );
          setState(() => _playingPreviewSongId = null);
        }
      }
    }
  }

  Future<void> _voteRating(dynamic song, int rating, {VoidCallback? onUpdated}) async {
    if (!_api.isUserIdentified) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: StageTheme.alertRed,
            content: Text("Selecciona tu perfil de músico antes de votar"),
          ),
        );
      }
      return;
    }

    final songId = song["id"] as int;
    final userName = _api.userName;
    final success = await _api.voteSongRating(songId, userName, rating);
    if (success) {
      // Actualizar localmente para reflejar el voto al instante en la hoja y en la lista
      final List<dynamic> votes = List<dynamic>.from((song["votes"] as List<dynamic>?) ?? []);
      final existingIdx = votes.indexWhere(
        (v) => v is Map && v["user_name"]?.toString().toLowerCase() == userName.toLowerCase(),
      );
      final updatedVote = {
        "user_name": userName,
        "rating": rating,
        "liked": rating >= 3,
      };
      if (existingIdx >= 0) {
        votes[existingIdx] = updatedVote;
      } else {
        votes.add(updatedVote);
      }
      double sum = 0;
      int count = 0;
      for (final v in votes) {
        if (v is Map) {
          final r = (v["rating"] as num?)?.toDouble() ?? (v["liked"] == true ? 5.0 : 1.0);
          sum += r;
          count++;
        }
      }
      song["votes"] = votes;
      song["total_votes"] = count;
      song["average_rating"] = count > 0 ? sum / count : 0.0;
      song["yes_votes"] = votes.where((v) => v is Map && v["liked"] == true).length;
      song["no_votes"] = votes.where((v) => v is Map && v["liked"] == false).length;

      onUpdated?.call();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: StageTheme.electricGreen,
            content: Text(
              "Valoración guardada: $rating ★",
              style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
            ),
          ),
        );
      }
      _loadSongs(silent: true);
    } else if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo registrar tu valoración. Comprueba la conexión."),
        ),
      );
    }
  }

  void _openRouletteSong() {
    final pool = _filteredSongs;
    if (pool.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("No hay temas en la lista actual para girar la ruleta"),
        ),
      );
      return;
    }
    final picked = pool[Random().nextInt(pool.length)];
    final title = (picked["title"] ?? "Tema").toString();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: StageTheme.amberGold,
        duration: const Duration(seconds: 2),
        content: Text(
          "🎲 ¡Al ataque: $title!",
          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
      ),
    );
    _showSongDetailSheet(picked);
  }

  Future<void> _shareEpkOnWhatsApp() async {
    final epkUrl = _api.publicUrl('/public/epk');
    final text = "🎸🔥 *OLLA GITANA - DOSSIER ARTÍSTICO (EPK)* 🔥🎸\n\n"
        "Aquí tienes nuestro dossier con info de la banda, repertorio y contratación:\n$epkUrl";
    final waUrl = "https://wa.me/?text=${Uri.encodeComponent(text)}";
    try {
      await launchUrl(Uri.parse(waUrl), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("No se pudo abrir WhatsApp")),
        );
      }
    }
  }

  Future<void> _changeStatus(int songId, String newStatus) async {
    final success = await _api.updateSongStatus(songId, newStatus);
    if (success) {
      _loadSongs(silent: true);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo cambiar el estado. Comprueba la conexión."),
        ),
      );
    }
  }

  Future<void> _confirmDeleteSong(int songId, String title) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: StageTheme.surface,
        title: const Text("Eliminar Canción"),
        content: Text("¿Deseas eliminar '$title' de la lista de propuestas?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancelar", style: TextStyle(color: StageTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: StageTheme.alertRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Eliminar", style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await _api.deleteSong(songId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: success ? StageTheme.electricGreen : StageTheme.alertRed,
            content: Text(success ? "'$title' eliminada correctamente" : "No se pudo eliminar la canción"),
          ),
        );
        if (success) _loadSongs();
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case "propuesta":
        return StageTheme.amberGold;
      case "para_ensayar":
        return StageTheme.neonBlue;
      case "en_repertorio":
        return StageTheme.electricGreen;
      case "descartada":
        return StageTheme.textMuted;
      default:
        return StageTheme.textSecondary;
    }
  }

  String _getStatusLabel(String status) {
    switch (status) {
      case "propuesta":
        return "Propuesta";
      case "para_ensayar":
        return "Ensayar";
      case "en_repertorio":
        return "Repertorio";
      case "descartada":
        return "Descartada";
      default:
        return status;
    }
  }

  IconData _getStatusIcon(String status) {
    switch (status) {
      case "propuesta": return Icons.thumb_up_outlined;
      case "para_ensayar": return Icons.queue_music;
      case "en_repertorio": return Icons.library_music;
      case "descartada": return Icons.thumb_down_outlined;
      default: return Icons.circle_outlined;
    }
  }

  /// Menú inline de cambio de estado al tocar el chip directamente en la lista compacta
  void _showInlineStatusMenu(BuildContext context, dynamic song) {
    final statusValues = ["propuesta", "para_ensayar", "en_repertorio", "descartada"];
    final currentStatus = song["status"] as String? ?? "";
    final RenderBox renderBox = context.findRenderObject() as RenderBox;
    final offset = renderBox.localToGlobal(Offset.zero);
    final size = renderBox.size;

    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        offset.dx,
        offset.dy + size.height,
        offset.dx + size.width,
        offset.dy + size.height + 4,
      ),
      color: StageTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: StageTheme.border),
      ),
      items: statusValues.map((status) {
        final color = _getStatusColor(status);
        final isSelected = status == currentStatus;
        return PopupMenuItem<String>(
          value: status,
          child: Row(
            children: [
              Icon(_getStatusIcon(status), color: color, size: 18),
              const SizedBox(width: 10),
              Text(
                _getStatusLabel(status),
                style: TextStyle(
                  color: isSelected ? color : StageTheme.textPrimary,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              if (isSelected) ...[ const Spacer(), Icon(Icons.check, color: color, size: 16) ],
            ],
          ),
        );
      }).toList(),
    ).then((newStatus) {
      if (newStatus != null && newStatus != currentStatus) {
        _changeStatus(song["id"] as int, newStatus);
      }
    });
  }

  Future<void> _shareRepertoireOnWhatsApp() async {
    List<dynamic> songsToShare = _songs;
    if (songsToShare.isEmpty) {
      songsToShare = await _api.getRepertoireSongs();
    }
    if (songsToShare.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("No hay canciones en el repertorio para compartir")),
        );
      }
      return;
    }

    final activeSongs = songsToShare.where((s) => s["status"] != "descartada").toList();
    final list = activeSongs.isNotEmpty ? activeSongs : songsToShare;

    final StringBuffer msg = StringBuffer();
    msg.writeln("🎸🔥 *OLLA GITANA - CATÁLOGO DE REPERTORIO* 🔥🎸\n");
    msg.writeln("¡Hola! 👋 Aquí tienes nuestro repertorio musical disponible para que elijas las canciones que más te gusten para tu evento o celebración:\n");
    msg.writeln("🎶 *CANCIONES DISPONIBLES:*");

    for (int i = 0; i < list.length; i++) {
      final song = list[i];
      final title = song["title"] ?? "Sin título";
      final artist = song["artist"] ?? "Artista";
      msg.writeln("${i + 1}. *${title.trim()}* - ${artist.trim()}");
    }

    msg.writeln();
    msg.writeln("✨ _Dinos cuáles son tus favoritas y preparamos el repertorio perfecto a tu medida._ 💃🕺🍻");
    msg.writeln("📞 *Contacto / Reservas Olla Gitana*");

    final whatsappUrl = "https://api.whatsapp.com/send?text=${Uri.encodeComponent(msg.toString())}";
    try {
      await launchUrl(Uri.parse(whatsappUrl), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("No se pudo abrir WhatsApp")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final songsToShow = _filteredSongs;
    final currentlyPlaying = _currentlyPlayingSong;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: _isSearchExpanded
            ? Container(
                height: 42,
                decoration: BoxDecoration(
                  color: StageTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: StageTheme.borderLight),
                ),
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  style: const TextStyle(fontSize: 14, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: "Buscar por título o artista...",
                    hintStyle: const TextStyle(color: StageTheme.textMuted, fontSize: 13),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20, color: StageTheme.flameOrange),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18, color: StageTheme.textSecondary),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = "");
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Repertorio",
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.5),
                  ),
                  ValueListenableBuilder<String>(
                    valueListenable: _api.userNameNotifier,
                    builder: (_, name, __) => Text(
                      _api.isUserIdentified ? "Músico: $name" : "Selecciona tu perfil de músico",
                      style: const TextStyle(fontSize: 11, color: StageTheme.textSecondary, fontWeight: FontWeight.normal),
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              _isSearchExpanded ? Icons.close_rounded : Icons.search_rounded,
              color: _isSearchExpanded ? StageTheme.flameOrange : StageTheme.textSecondary,
              size: 22,
            ),
            tooltip: _isSearchExpanded ? "Cerrar búsqueda" : "Buscar canción",
            onPressed: () {
              setState(() {
                _isSearchExpanded = !_isSearchExpanded;
                if (!_isSearchExpanded) {
                  _searchController.clear();
                  _searchQuery = "";
                }
              });
            },
          ),
          if (!_isSearchExpanded) ...[
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.casino, color: StageTheme.amberGold, size: 22),
              tooltip: "Modo ruleta",
              onPressed: _openRouletteSong,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.insights, color: StageTheme.electricGreen, size: 22),
              tooltip: "Estadísticas",
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const StatsScreen()),
                );
              },
            ),
            ProfileAppBarButton(onProfileChanged: () => setState(() {})),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: StageTheme.amberGold, size: 22),
              tooltip: "Más opciones",
              onSelected: (value) {
                if (value == "view") {
                  setState(() {
                    _viewMode = _viewMode == _ViewMode.compact
                        ? _ViewMode.cards
                        : _viewMode == _ViewMode.cards
                            ? _ViewMode.ultraCompact
                            : _ViewMode.compact;
                  });
                } else if (value == "share_catalog") {
                  _shareRepertoireOnWhatsApp();
                } else if (value == "share_epk") {
                  _shareEpkOnWhatsApp();
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem<String>(
                  value: "view",
                  child: Row(
                    children: [
                      Icon(
                        _viewMode == _ViewMode.compact
                            ? Icons.grid_view_rounded
                            : _viewMode == _ViewMode.cards
                                ? Icons.view_agenda_rounded
                                : Icons.view_list_rounded,
                        size: 18,
                        color: StageTheme.amberGold,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _viewMode == _ViewMode.compact
                            ? "Vista tarjetas"
                            : _viewMode == _ViewMode.cards
                                ? "Vista ultra-compacta"
                                : "Vista compacta",
                      ),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: "share_catalog",
                  child: Row(
                    children: [
                      Icon(Icons.share_rounded, size: 18, color: StageTheme.electricGreen),
                      SizedBox(width: 10),
                      Text("Compartir catálogo en WhatsApp"),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: "share_epk",
                  child: Row(
                    children: [
                      Icon(Icons.public, size: 18, color: StageTheme.flameOrange),
                      SizedBox(width: 10),
                      Text("Compartir dossier (EPK)"),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(width: 2),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Aviso si se pierde la sincronización en vivo
              if (!_wsConnected)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  color: StageTheme.alertRed.withValues(alpha: 0.15),
                  child: const Row(
                    children: [
                      Icon(Icons.cloud_off_rounded, size: 16, color: StageTheme.alertRed),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          "Sin conexión en vivo — reintentando sincronizar con la sala...",
                          style: TextStyle(color: StageTheme.alertRed, fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),

              // Filtros tipo Pill con badges y animación
              _buildFilterBar(),

              // Sub-barra informativa con contador elegante y filtros activos
              if (!_isLoading)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _searchQuery.isNotEmpty
                              ? "${songsToShow.length} de ${_songs.length} canciones encontradas"
                              : "${songsToShow.length} ${_selectedFilter == 'todas' ? 'temas en total' : _getStatusLabel(_selectedFilter).toLowerCase()}",
                          style: const TextStyle(color: StageTheme.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() => _groupByArtist = !_groupByArtist),
                        icon: Icon(
                          _groupByArtist ? Icons.view_list_rounded : Icons.workspaces_outline,
                          size: 14,
                          color: _groupByArtist ? StageTheme.flameOrange : StageTheme.textMuted,
                        ),
                        label: Text(
                          _groupByArtist ? "Lista plana" : "Agrupar por grupo",
                          style: TextStyle(
                            color: _groupByArtist ? StageTheme.flameOrange : StageTheme.textMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      if (_searchQuery.isNotEmpty) const SizedBox(width: 8),
                      if (_searchQuery.isNotEmpty)
                        GestureDetector(
                          onTap: () {
                            _searchController.clear();
                            setState(() => _searchQuery = "");
                          },
                          child: const Text(
                            "Limpiar filtro",
                            style: TextStyle(color: StageTheme.flameOrange, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ),
                    ],
                  ),
                ),

              // Lista principal de canciones
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: StageTheme.flameOrange))
                    : songsToShow.isEmpty
                        ? RefreshIndicator(
                            onRefresh: () => _loadSongs(),
                            color: StageTheme.flameOrange,
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              child: Padding(
                                padding: const EdgeInsets.all(36.0),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(height: 32),
                                    Container(
                                      width: 72,
                                      height: 72,
                                      decoration: BoxDecoration(
                                        color: StageTheme.surfaceElevated,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: StageTheme.border),
                                      ),
                                      child: const Icon(Icons.music_off_rounded, size: 36, color: StageTheme.textMuted),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      _searchQuery.isNotEmpty
                                          ? "Sin resultados para '$_searchQuery'"
                                          : "No hay canciones en esta categoría",
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: StageTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _searchQuery.isNotEmpty
                                          ? "Prueba buscando con otro término o borra la búsqueda"
                                          : "Propón un tema para ensayar o añadir al repertorio",
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: StageTheme.textSecondary, fontSize: 13),
                                    ),
                                    const SizedBox(height: 20),
                                    ElevatedButton.icon(
                                      icon: const Icon(Icons.add_rounded, size: 18),
                                      label: const Text("Proponer tema"),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: StageTheme.flameOrange,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                                      ),
                                      onPressed: () => _showAddSongDialog(),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: () => _loadSongs(),
                            color: StageTheme.flameOrange,
                            child: _groupByArtist
                                ? _buildGroupedList(songsToShow)
                                : _viewMode == _ViewMode.compact
                                    ? _buildCompactList(songsToShow)
                                    : _viewMode == _ViewMode.cards
                                        ? _buildCardList(songsToShow)
                                        : _buildUltraCompactList(songsToShow),
                          ),
              ),

              // Espacio reservado para el mini player flotante inferior
              if (currentlyPlaying != null) const SizedBox(height: 74),
            ],
          ),

          // Mini Reproductor Flotante persistente estilo Spotify/Apple Music
          if (currentlyPlaying != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: _buildBottomPreviewPlayer(currentlyPlaying),
            ),
        ],
      ),
      floatingActionButton: currentlyPlaying != null
          ? null
          : FloatingActionButton.extended(
              backgroundColor: StageTheme.flameOrange,
              elevation: 6,
              icon: const Icon(Icons.add_rounded, color: Colors.white, size: 22),
              label: const Text("Proponer", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
              onPressed: () => _showAddSongDialog(),
            ),
    );
  }

  /// Barra de filtros estilo Pill con conteos en vivo y degradado vibrante
  Widget _buildFilterBar() {
    final counts = _filterCounts;

    return Container(
      color: StageTheme.background,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          children: _filters.map((filter) {
            final key = filter.$1;
            final label = filter.$2;
            final icon = filter.$3;
            final isSelected = _selectedFilter == key;
            final count = counts[key] ?? 0;

            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: () {
                  setState(() => _selectedFilter = key);
                  _loadSongs();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    gradient: isSelected ? StageTheme.flameGradient : null,
                    color: isSelected ? null : StageTheme.surfaceElevated,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isSelected ? Colors.transparent : StageTheme.border,
                      width: 1,
                    ),
                    boxShadow: isSelected ? StageTheme.glowOrange : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 14,
                        color: isSelected ? Colors.white : StageTheme.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                          color: isSelected ? Colors.white : StageTheme.textSecondary,
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? Colors.black.withValues(alpha: 0.25)
                                : StageTheme.background,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            "$count",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isSelected ? Colors.white : StageTheme.amberGold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        // Margen final para que el último chip no quede pegado/cortado en el borde
        padding: const EdgeInsets.only(right: 12),
      ),
    );
  }

  /// Vista compacta: muchas canciones por pantalla, estilo lista de Spotify
  Widget _buildCompactList(List<dynamic> songs) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      itemCount: songs.length,
      itemBuilder: (context, index) => _buildCompactSongTile(songs[index]),
    );
  }

  /// Fila compacta reutilizable: lista normal y listas agrupadas por grupo.
  Widget _buildCompactSongTile(dynamic song) {
    final isPlayingThis = _playingPreviewSongId == song["id"] as int?;
    final statusColor = _getStatusColor(song["status"] as String? ?? "");

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: isPlayingThis
            ? StageTheme.flameOrange.withValues(alpha: 0.12)
            : StageTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isPlayingThis
              ? StageTheme.flameOrange.withValues(alpha: 0.6)
              : StageTheme.border,
          width: isPlayingThis ? 1.2 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Indicador de color lateral del estado
            Container(width: 4.5, color: statusColor),
            Expanded(
              child: InkWell(
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
                onTap: () => _showSongDetailSheet(song),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: Row(
                    children: [
                      // Portada pequeña con esquinas redondeadas
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: song["cover_url"] != null
                            ? Image.network(
                                song["cover_url"] as String,
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _placeholderCover(46),
                              )
                            : _placeholderCover(46),
                      ),
                      const SizedBox(width: 11),
                      // Título y artista
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              song["title"] as String? ?? "",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: isPlayingThis ? StageTheme.flameOrange : StageTheme.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              song["artist"] as String? ?? "",
                              style: const TextStyle(color: StageTheme.textSecondary, fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Indicador de votos Sí/No y chip de estado
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Contador de votos sí/no compacto
                          _buildVoteIndicatorCompact(song),
                          const SizedBox(height: 4),
                          // Chip de estado interactivo rápido
                          GestureDetector(
                            onTap: () => _showInlineStatusMenu(context, song),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: _getStatusColor(song["status"] as String? ?? "").withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: _getStatusColor(song["status"] as String? ?? "").withValues(alpha: 0.5), width: 1),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _getStatusLabel(song["status"] as String? ?? ""),
                                    style: TextStyle(fontSize: 10, color: _getStatusColor(song["status"] as String? ?? ""), fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(Icons.arrow_drop_down, size: 12, color: _getStatusColor(song["status"] as String? ?? "")),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      // Botón Play/Pause circular moderno
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                        icon: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            gradient: isPlayingThis ? StageTheme.flameGradient : null,
                            color: isPlayingThis ? null : StageTheme.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isPlayingThis ? Colors.transparent : StageTheme.border,
                            ),
                          ),
                          child: Icon(
                            isPlayingThis ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: isPlayingThis
                                ? Colors.white
                                : (song["preview_url"] != null ? StageTheme.flameOrange : StageTheme.textMuted),
                            size: 20,
                          ),
                        ),
                        onPressed: () => _togglePreview(song["id"] as int, song["preview_url"] as String?),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Agrupa las canciones por grupo/artista en secciones desplegables.
  Widget _buildGroupedList(List<dynamic> songs) {
    final Map<String, List<dynamic>> groups = <String, List<dynamic>>{};
    for (final song in songs) {
      final raw = (song["artist"] ?? "").toString().trim();
      final artist = raw.isEmpty ? "Sin artista" : raw;
      groups.putIfAbsent(artist, () => <dynamic>[]).add(song);
    }
    final artists = groups.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      itemCount: artists.length,
      itemBuilder: (context, index) {
        final artist = artists[index];
        final items = groups[artist]!;
        final expanded = _expandedGroups.contains(artist);

        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: StageTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: StageTheme.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: PageStorageKey<String>("artist-group-$artist"),
              initiallyExpanded: expanded,
              onExpansionChanged: (open) {
                setState(() {
                  if (open) {
                    _expandedGroups.add(artist);
                  } else {
                    _expandedGroups.remove(artist);
                  }
                });
              },
              tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              childrenPadding: const EdgeInsets.fromLTRB(0, 0, 0, 6),
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: StageTheme.flameOrange.withValues(alpha: 0.18),
                child: Text(
                  artist.substring(0, 1).toUpperCase(),
                  style: const TextStyle(color: StageTheme.flameOrange, fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
              title: Text(
                artist,
                style: const TextStyle(color: StageTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                "${items.length} tema${items.length == 1 ? "" : "s"}",
                style: const TextStyle(color: StageTheme.textMuted, fontSize: 11),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.filter_alt_outlined, size: 18, color: StageTheme.amberGold),
                    tooltip: "Ver solo $artist",
                    onPressed: () => _filterByArtist(artist),
                  ),
                  Icon(
                    expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: StageTheme.textSecondary,
                    size: 20,
                  ),
                ],
              ),
              children: items.map<Widget>((song) => _buildCompactSongTile(song)).toList(),
            ),
          ),
        );
      },
    );
  }

  /// Filtra la lista por un grupo concreto (usa la búsqueda existente).
  void _filterByArtist(String artist) {
    _searchController.text = artist;
    setState(() {
      _searchQuery = artist;
      _isSearchExpanded = true;
      _expandedGroups.add(artist);
    });
  }

  /// Vista tarjetas: más detallada, estilo tarjeta de streaming moderna
  Widget _buildCardList(List<dynamic> songs) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      itemCount: songs.length,
      itemBuilder: (context, index) {
        final song = songs[index];
        final isPlayingThis = _playingPreviewSongId == song["id"] as int?;
        final statusColor = _getStatusColor(song["status"] as String? ?? "");

        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            gradient: StageTheme.cardGradient,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isPlayingThis ? StageTheme.flameOrange : StageTheme.border,
              width: isPlayingThis ? 1.5 : 1.0,
            ),
            boxShadow: isPlayingThis ? StageTheme.glowOrange : [
              BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 2)),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(14.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Carátula grande con esquinas suaves
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: song["cover_url"] != null
                          ? Image.network(
                              song["cover_url"] as String,
                              width: 68,
                              height: 68,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => _placeholderCover(68),
                            )
                          : _placeholderCover(68),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song["title"] as String? ?? "",
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, letterSpacing: -0.2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            song["artist"] as String? ?? "",
                            style: const TextStyle(color: StageTheme.textSecondary, fontSize: 14),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                            ),
                            child: Text(
                              _getStatusLabel(song["status"] as String? ?? ""),
                              style: TextStyle(fontSize: 10, color: statusColor, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      iconSize: 44,
                      icon: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: isPlayingThis ? StageTheme.flameGradient : null,
                          color: isPlayingThis ? null : StageTheme.surfaceElevated,
                          shape: BoxShape.circle,
                          border: Border.all(color: isPlayingThis ? Colors.transparent : StageTheme.border),
                        ),
                        child: Icon(
                          isPlayingThis ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: isPlayingThis ? Colors.white : StageTheme.flameOrange,
                          size: 26,
                        ),
                      ),
                      onPressed: () => _togglePreview(song["id"] as int, song["preview_url"] as String?),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(color: StageTheme.border, height: 1),
                const SizedBox(height: 10),
                _buildVoteSection(song),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Helper de valoración media y voto individual (soporta rating 1..5 y votos antiguos liked)
  double _songAverageRating(dynamic song) {
    final raw = (song["average_rating"] as num?)?.toDouble();
    if (raw != null && raw > 0) return raw;
    final votes = (song["votes"] as List<dynamic>?) ?? [];
    if (votes.isEmpty) return 0.0;
    double sum = 0;
    int count = 0;
    for (final v in votes) {
      if (v is Map) {
        sum += (v["rating"] as num?)?.toDouble() ?? (v["liked"] == true ? 5.0 : 1.0);
        count++;
      }
    }
    return count > 0 ? sum / count : 0.0;
  }

  int _voteRatingValue(Map<String, dynamic> vote) {
    final r = (vote["rating"] as num?)?.round();
    if (r != null && r >= 1 && r <= 5) return r;
    return vote["liked"] == true ? 5 : 1;
  }

  /// Widget compacto de valoración para la vista lista
  Widget _buildVoteIndicatorCompact(dynamic song) {
    final votes = (song["votes"] as List<dynamic>?) ?? [];
    final totalVotes = (song["total_votes"] as num?)?.toInt() ?? votes.length;
    final avg = _songAverageRating(song);

    Color countColor = StageTheme.textMuted;
    if (avg >= 4.0) {
      countColor = StageTheme.electricGreen;
    } else if (avg >= 2.5) {
      countColor = StageTheme.amberGold;
    } else if (totalVotes > 0) {
      countColor = StageTheme.alertRed;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          totalVotes > 0 ? Icons.star_rounded : Icons.star_border_rounded,
          size: 13,
          color: totalVotes > 0 ? StageTheme.amberGold : StageTheme.textMuted,
        ),
        const SizedBox(width: 2),
        Text(
          totalVotes > 0 ? "${avg.toStringAsFixed(1)} ($totalVotes)" : "—",
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: countColor),
        ),
      ],
    );
  }

  /// Sección completa de valoración 1–5 estrellas con panel de votantes (cards y detail sheet)
  Widget _buildVoteSection(dynamic song, {VoidCallback? onUpdated}) {
    final votes = (song["votes"] as List<dynamic>?) ?? [];
    final totalVotes = (song["total_votes"] as num?)?.toInt() ?? votes.length;
    final avgRating = _songAverageRating(song);
    final songId = song["id"] as int;

    Map<String, dynamic>? myVote;
    for (final v in votes) {
      if (v is Map && v["user_name"]?.toString().toLowerCase() == _api.userName.toLowerCase()) {
        myVote = Map<String, dynamic>.from(v);
        break;
      }
    }
    final myRating = myVote != null ? _voteRatingValue(myVote) : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              "Valoración de la banda",
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: StageTheme.textSecondary),
            ),
            const Spacer(),
            _buildStatusMenu(song),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, color: StageTheme.alertRed, size: 20),
              tooltip: "Eliminar canción",
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              onPressed: () => _confirmDeleteSong(songId, song["title"] as String? ?? "Canción"),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // 5 estrellas tocables (>=36px área táctil)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: StageTheme.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: myRating > 0 ? StageTheme.amberGold.withValues(alpha: 0.5) : StageTheme.border,
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (i) {
                  final star = i + 1;
                  final filled = star <= myRating;
                  return InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _voteRating(song, star, onUpdated: onUpdated),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        filled ? Icons.star_rounded : Icons.star_border_rounded,
                        size: 34,
                        color: filled ? StageTheme.amberGold : StageTheme.textMuted,
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 4),
              Text(
                "Media ${avgRating.toStringAsFixed(1)} ★ · $totalVotes voto${totalVotes == 1 ? '' : 's'}",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: totalVotes > 0 ? StageTheme.amberGold : StageTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        // Panel de quién ha votado (nombre + rating)
        if (votes.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: votes.whereType<Map>().map<Widget>((raw) {
              final v = Map<String, dynamic>.from(raw);
              final name = v["user_name"]?.toString() ?? "";
              final r = _voteRatingValue(v);
              final isMe = name.toLowerCase() == _api.userName.toLowerCase();
              final voteColor = r >= 4
                  ? StageTheme.electricGreen
                  : r == 3
                      ? StageTheme.amberGold
                      : StageTheme.alertRed;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isMe ? voteColor.withValues(alpha: 0.18) : StageTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isMe ? voteColor : StageTheme.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: isMe ? FontWeight.bold : FontWeight.normal,
                        color: isMe ? voteColor : StageTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      "$r ★",
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: voteColor,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  /// Vista ultra-compacta: máxima densidad, solo texto, sin portadas — ideal para 50+ canciones
  Widget _buildUltraCompactList(List<dynamic> songs) {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      itemCount: songs.length,
      itemBuilder: (context, index) {
        final song = songs[index];
        final songId = song["id"] as int;
        final statusColor = _getStatusColor(song["status"] as String? ?? "");
        final isPlayingThis = _playingPreviewSongId == songId;
        final totalVotes = (song["total_votes"] as num?)?.toInt() ?? ((song["votes"] as List<dynamic>?)?.length ?? 0);
        final avgRating = _songAverageRating(song);

        Color voteColor = StageTheme.textMuted;
        if (avgRating >= 4.0) {
          voteColor = StageTheme.electricGreen;
        } else if (avgRating >= 2.5) {
          voteColor = StageTheme.amberGold;
        } else if (totalVotes > 0) {
          voteColor = StageTheme.alertRed;
        }

        return InkWell(
          onTap: () => _showSongDetailSheet(song),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 1.5),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isPlayingThis
                  ? StageTheme.flameOrange.withValues(alpha: 0.1)
                  : index.isEven
                      ? StageTheme.surfaceElevated
                      : StageTheme.background,
              borderRadius: BorderRadius.circular(8),
              border: isPlayingThis
                  ? Border.all(color: StageTheme.flameOrange.withValues(alpha: 0.5))
                  : Border.all(color: Colors.transparent),
            ),
            child: Row(
              children: [
                // Índice numérico
                SizedBox(
                  width: 28,
                  child: Text(
                    "${index + 1}",
                    style: const TextStyle(fontSize: 11, color: StageTheme.textMuted, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.right,
                  ),
                ),
                const SizedBox(width: 8),
                // Indicador lateral de estado (línea fina)
                Container(width: 3, height: 28, decoration: BoxDecoration(color: statusColor, borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 8),
                // Título + Artista
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        song["title"] as String? ?? "",
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isPlayingThis ? StageTheme.flameOrange : StageTheme.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        song["artist"] as String? ?? "",
                        style: const TextStyle(fontSize: 11, color: StageTheme.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                // Valoración media compacta
                Text(
                  totalVotes > 0 ? "${avgRating.toStringAsFixed(1)}★" : "—",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: voteColor),
                ),
                const SizedBox(width: 6),
                // Play mini
                GestureDetector(
                  onTap: () => _togglePreview(songId, song["preview_url"] as String?),
                  child: Icon(
                    isPlayingThis ? Icons.pause_circle_filled : Icons.play_circle_outline,
                    size: 22,
                    color: isPlayingThis
                        ? StageTheme.flameOrange
                        : (song["preview_url"] != null ? StageTheme.textSecondary : StageTheme.textMuted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomPreviewPlayer(dynamic song) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: StageTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: StageTheme.flameOrange, width: 1.5),
        boxShadow: StageTheme.glowOrange,
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: song["cover_url"] != null
                ? Image.network(
                    song["cover_url"] as String,
                    width: 42,
                    height: 42,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _placeholderCover(42),
                  )
                : _placeholderCover(42),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.graphic_eq_rounded, size: 14, color: StageTheme.flameOrange),
                    const SizedBox(width: 4),
                    const Text(
                      "REPRODUCIENDO SNIPPET 30s",
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: StageTheme.flameOrange, letterSpacing: 0.5),
                    ),
                  ],
                ),
                Text(
                  song["title"] ?? "",
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  song["artist"] ?? "",
                  style: const TextStyle(fontSize: 11, color: StageTheme.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.stop_circle_rounded, color: StageTheme.flameOrange, size: 36),
            tooltip: "Detener preview",
            onPressed: () => _togglePreview(song["id"] as int, song["preview_url"] as String?),
          ),
        ],
      ),
    );
  }

  Widget _placeholderCover(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: StageTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(size * 0.125),
      ),
      child: Icon(Icons.music_note, color: StageTheme.flameOrange, size: size * 0.5),
    );
  }

  /// Notas compartidas del tema: cualquier músico puede verlas o editarlas.
  /// Sirven para no perder indicaciones ("bajar medio tono", "aquí entra el solo").
  Widget _buildNotesSection(dynamic song, VoidCallback onChanged) {
    final notes = (song["notes"] as String?) ?? "";
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StageTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: StageTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sticky_note_2_outlined, size: 18, color: StageTheme.amberGold),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  "Notas del tema",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.edit, size: 16),
                label: Text(notes.isEmpty ? "Añadir" : "Editar", style: const TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(foregroundColor: StageTheme.amberGold),
                onPressed: () => _editSongNotes(song, onChanged),
              ),
            ],
          ),
          if (notes.isNotEmpty)
            Text(
              notes,
              style: const TextStyle(fontSize: 13, color: StageTheme.textPrimary, height: 1.4),
            )
          else
            const Text(
              "Sin notas todavía. Añade tonalidad, arreglos o entradas para el directo.",
              style: TextStyle(fontSize: 12, color: StageTheme.textMuted),
            ),
        ],
      ),
    );
  }

  Future<void> _editSongNotes(dynamic song, VoidCallback onChanged) async {
    final controller = TextEditingController(text: (song["notes"] as String?) ?? "");
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: StageTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: StageTheme.border),
        ),
        title: const Text("Notas del tema"),
        content: TextField(
          controller: controller,
          maxLines: 4,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: "Ej: Bajar medio tono, aquí entra el solo, cuenta 4 antes del estribillo...",
            filled: true,
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancelar", style: TextStyle(color: StageTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: StageTheme.flameOrange, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Guardar"),
          ),
        ],
      ),
    );

    if (result == true) {
      final ok = await _api.updateSongNotes(song["id"] as int, controller.text.trim());
      if (ok) {
        song["notes"] = controller.text.trim();
        onChanged();
        _loadSongs(silent: true);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: StageTheme.alertRed,
            content: Text("No se pudieron guardar las notas. Comprueba la conexión."),
          ),
        );
      }
    }
  }

  Widget _buildStatusMenu(dynamic song) {
    final statusColor = _getStatusColor(song["status"] as String? ?? "");
    return PopupMenuButton<String>(
      onSelected: (newStatus) => _changeStatus(song["id"] as int, newStatus),
      itemBuilder: (ctx) => [
        const PopupMenuItem(value: "propuesta", child: Text("Propuesta")),
        const PopupMenuItem(value: "para_ensayar", child: Text("Para Ensayar")),
        const PopupMenuItem(value: "en_repertorio", child: Text("En Repertorio")),
        const PopupMenuItem(value: "descartada", child: Text("Descartada")),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: statusColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _getStatusLabel(song["status"] as String? ?? ""),
              style: TextStyle(
                color: statusColor,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down, color: statusColor, size: 16),
          ],
        ),
      ),
    );
  }

  /// Bottom sheet con detalle completo de la canción (accesible desde la vista compacta)
  void _showSongDetailSheet(dynamic song) {
    showStageSheet(
      context: context,
      title: "Detalle del tema",
      builder: (ctx, _) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Portada grande
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: song["cover_url"] != null
                            ? Image.network(
                                song["cover_url"] as String,
                                width: 90,
                                height: 90,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _placeholderCover(90),
                              )
                            : _placeholderCover(90),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song["title"] as String? ?? "",
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              song["artist"] as String? ?? "",
                              style: const TextStyle(color: StageTheme.textSecondary, fontSize: 15),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "Propuesta por: ${song["proposed_by"]}",
                              style: const TextStyle(color: StageTheme.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Play preview
                  ElevatedButton.icon(
                    icon: Icon(
                      _playingPreviewSongId == song["id"] ? Icons.stop_circle : Icons.play_circle_fill,
                      size: 22,
                    ),
                    label: Text(
                      _playingPreviewSongId == song["id"] ? "Parar preview" : "Escuchar preview 30s",
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: song["preview_url"] != null ? StageTheme.flameOrange : StageTheme.surfaceElevated,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 44),
                    ),
                    onPressed: () {
                      _togglePreview(song["id"] as int, song["preview_url"] as String?);
                      setSheetState(() {});
                    },
                  ),
                  const SizedBox(height: 12),

                  // Sección de valoración 1–5 estrellas
                  _buildVoteSection(song, onUpdated: () => setSheetState(() {})),
                  const SizedBox(height: 16),

                  // Notas del tema: tonalidad, arreglos, entradas, avisos
                  _buildNotesSection(song, () => setSheetState(() {})),
                  const SizedBox(height: 12),

                  // Acciones: cerrar o eliminar
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.close, color: StageTheme.textSecondary),
                        label: const Text("Cerrar", style: TextStyle(color: StageTheme.textSecondary)),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline, color: StageTheme.alertRed),
                        label: const Text("Eliminar", style: TextStyle(color: StageTheme.alertRed)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _confirmDeleteSong(song["id"] as int, song["title"] as String? ?? "Canción");
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showAddSongDialog() {
    final TextEditingController searchCtrl = TextEditingController();
    final AudioPlayer dialogPlayer = AudioPlayer();
    List<dynamic> spotifyResults = [];
    final Set<int> selected = <int>{};
    bool searching = false;
    bool loadingMore = false;
    bool adding = false;
    bool hasMore = false;
    bool searchedOnce = false;
    String lastQuery = "";
    String? playingUrl;
    const int pageSize = 15;

    String trackKey(dynamic t) {
      final id = (t["spotify_id"] ?? "").toString();
      if (id.isNotEmpty) return id;
      return "${(t["title"] ?? "").toString().toLowerCase()}|${(t["artist"] ?? "").toString().toLowerCase()}";
    }

    showStageSheet(
      context: context,
      title: "Proponer Tema",
      builder: (ctx, _) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            dialogPlayer.playerStateStream.listen((state) {
              if (state.processingState == ProcessingState.completed) {
                setModalState(() => playingUrl = null);
              }
            });

            Future<void> doSearch() async {
              final q = searchCtrl.text.trim();
              if (q.isEmpty) return;
              setModalState(() => searching = true);
              final res = await _api.searchSpotify(q, limit: pageSize, offset: 0);
              setModalState(() {
                spotifyResults = res;
                lastQuery = q;
                selected.clear();
                searching = false;
                searchedOnce = true;
                hasMore = res.length >= pageSize;
              });
            }

            Future<void> loadMore() async {
              if (lastQuery.isEmpty || loadingMore) return;
              setModalState(() => loadingMore = true);
              final res = await _api.searchSpotify(lastQuery, limit: pageSize, offset: spotifyResults.length);
              setModalState(() {
                final seen = spotifyResults.map(trackKey).toSet();
                final nuevos = res.where((t) => !seen.contains(trackKey(t))).toList();
                spotifyResults.addAll(nuevos);
                loadingMore = false;
                hasMore = nuevos.isNotEmpty;
              });
            }

            Future<void> addSelected() async {
              if (selected.isEmpty || adding) return;
              setModalState(() => adding = true);
              final existentes = _songs
                  .map((s) => "${(s["title"] ?? "").toString().toLowerCase().trim()}|${(s["artist"] ?? "").toString().toLowerCase().trim()}")
                  .toSet();
              int ok = 0, dup = 0, fail = 0;
              final indices = selected.toList()..sort();
              for (final i in indices) {
                if (i < 0 || i >= spotifyResults.length) continue;
                final track = spotifyResults[i];
                final key = "${(track["title"] ?? "").toString().toLowerCase().trim()}|${(track["artist"] ?? "").toString().toLowerCase().trim()}";
                if (existentes.contains(key)) {
                  dup++;
                  continue;
                }
                final res = await _api.createSongProposal(
                  title: track["title"],
                  artist: track["artist"],
                  album: track["album"],
                  coverUrl: track["cover_url"],
                  previewUrl: track["preview_url"],
                  spotifyId: track["spotify_id"],
                );
                if (res != null) {
                  ok++;
                  existentes.add(key);
                } else {
                  fail++;
                }
              }
              await dialogPlayer.stop();
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              _loadSongs(silent: true);
              final partes = <String>[];
              if (ok > 0) partes.add("$ok tema${ok == 1 ? "" : "s"} añadido${ok == 1 ? "" : "s"}");
              if (dup > 0) partes.add("$dup ya estaba${dup == 1 ? "" : "n"}");
              if (fail > 0) partes.add("$fail no se pudo añadir");
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(partes.isEmpty ? "No se añadió ningún tema" : partes.join(" · "))),
              );
            }

            Future<void> toggleDialogPreview(String? url) async {
              if (url == null || url.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text("Esta canción no tiene preview de 30s disponible")),
                );
                return;
              }
              if (playingUrl == url) {
                await dialogPlayer.stop();
                setModalState(() => playingUrl = null);
              } else {
                await dialogPlayer.stop();
                setModalState(() => playingUrl = url);
                try {
                  final fullUrl = _api.getFullUrl(url);
                  await dialogPlayer.setUrl(fullUrl);
                  await dialogPlayer.play();
                } catch (_) {
                  setModalState(() => playingUrl = null);
                }
              }
            }

            return Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: searchCtrl,
                            decoration: InputDecoration(
                              hintText: "Buscar grupo o canción...",
                              filled: true,
                              fillColor: StageTheme.surfaceElevated,
                              prefixIcon: const Icon(Icons.search, color: StageTheme.flameOrange),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            onSubmitted: (_) => doSearch(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: searching ? null : doSearch,
                          child: searching
                              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text("Buscar"),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (searchedOnce && spotifyResults.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          "${spotifyResults.length} resultados · toca las canciones para seleccionarlas",
                          style: const TextStyle(color: StageTheme.textMuted, fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: spotifyResults.isEmpty
                          ? Center(
                              child: Text(
                                searchedOnce
                                    ? "Sin resultados para \"${searchCtrl.text.trim()}\""
                                    : "Busca un grupo, selecciona varias canciones y añádelas de una vez",
                                style: const TextStyle(color: StageTheme.textMuted),
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.builder(
                              itemCount: spotifyResults.length + 1,
                              itemBuilder: (ctx, index) {
                                if (index == spotifyResults.length) {
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: Center(
                                      child: hasMore
                                          ? TextButton.icon(
                                              onPressed: loadingMore ? null : loadMore,
                                              icon: loadingMore
                                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                                  : const Icon(Icons.expand_more, size: 20),
                                              label: Text(
                                                loadingMore ? "Buscando más..." : "Más resultados de \"$lastQuery\"",
                                                style: const TextStyle(fontSize: 13),
                                              ),
                                            )
                                          : const Text(
                                              "No hay más resultados",
                                              style: TextStyle(color: StageTheme.textMuted, fontSize: 12),
                                            ),
                                    ),
                                  );
                                }

                                final track = spotifyResults[index];
                                final isPlaying = playingUrl == track["preview_url"];
                                final isSelected = selected.contains(index);

                                void toggle() {
                                  setModalState(() {
                                    if (isSelected) {
                                      selected.remove(index);
                                    } else {
                                      selected.add(index);
                                    }
                                  });
                                }

                                return ListTile(
                                  onTap: toggle,
                                  selected: isSelected,
                                  selectedTileColor: StageTheme.flameOrange.withValues(alpha: 0.10),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  leading: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: track["cover_url"] != null
                                        ? Image.network(track["cover_url"] as String, width: 48, height: 48, fit: BoxFit.cover)
                                        : Container(width: 48, height: 48, color: StageTheme.surfaceElevated),
                                  ),
                                  title: Text(track["title"] as String? ?? "", style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: Text(track["artist"] as String? ?? ""),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        iconSize: 30,
                                        icon: Icon(
                                          isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
                                          color: track["preview_url"] != null ? StageTheme.flameOrange : StageTheme.textMuted,
                                        ),
                                        tooltip: "Escuchar preview de 30s",
                                        onPressed: () => toggleDialogPreview(track["preview_url"] as String?),
                                      ),
                                      Checkbox(
                                        value: isSelected,
                                        activeColor: StageTheme.flameOrange,
                                        onChanged: (_) => toggle(),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        icon: adding
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.playlist_add, size: 20),
                        label: Text(
                          selected.isEmpty
                              ? "Selecciona temas para añadir"
                              : "Añadir ${selected.length} tema${selected.length == 1 ? "" : "s"}",
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: StageTheme.flameOrange,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: selected.isEmpty || adding ? null : addSelected,
                      ),
                    ),
                  ],
                ),
              );
          },
        );
      },
    ).whenComplete(() {
      dialogPlayer.dispose();
    });
  }
}

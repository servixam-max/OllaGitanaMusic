import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/stage_theme.dart';

class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  final ApiClient _api = ApiClient();
  Map<String, dynamic>? _stats;
  bool _isLoading = true;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    final data = await _api.getBandStats();
    if (!mounted) return;
    setState(() {
      _stats = data;
      _isLoading = false;
      _hasError = data == null;
    });
  }

  String _formatNextDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return "Fecha por confirmar";
    try {
      final dt = DateTime.parse(raw);
      const months = [
        "ene", "feb", "mar", "abr", "may", "jun",
        "jul", "ago", "sep", "oct", "nov", "dic"
      ];
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      return "${dt.day} ${months[dt.month - 1]} ${dt.year} · $h:${m}h";
    } catch (_) {
      return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Estadísticas de la Banda"),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: StageTheme.amberGold),
            tooltip: "Actualizar estadísticas",
            onPressed: _isLoading ? null : _loadStats,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: StageTheme.flameOrange))
          : _hasError || _stats == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.insights_rounded, size: 56, color: StageTheme.textMuted),
                        const SizedBox(height: 16),
                        const Text(
                          "No se pudieron cargar las estadísticas",
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          "Comprueba la conexión e inténtalo de nuevo.",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: StageTheme.textSecondary, fontSize: 13),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text("Reintentar"),
                          onPressed: _loadStats,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadStats,
                  color: StageTheme.flameOrange,
                  child: _buildStatsContent(_stats!),
                ),
    );
  }

  Widget _buildStatsContent(Map<String, dynamic> stats) {
    final songs = (stats["songs"] as Map?) ?? {};
    final byStatus = (songs["by_status"] as Map?) ?? {};
    final totalSongs = (songs["total"] as num?)?.toInt() ?? 0;
    final withPreview = (songs["with_preview"] as num?)?.toInt() ?? 0;
    final avgRating = (songs["avg_rating"] as num?)?.toDouble() ?? 0.0;

    final votes = (stats["votes"] as Map?) ?? {};
    final totalVotes = (votes["total"] as num?)?.toInt() ?? 0;
    final perMember = (votes["per_member"] as List<dynamic>?) ?? [];

    final members = (stats["members"] as Map?) ?? {};
    final totalMembers = (members["total"] as num?)?.toInt() ?? 0;

    final events = (stats["events"] as Map?) ?? {};
    final totalEvents = (events["total"] as num?)?.toInt() ?? 0;
    final upcomingEvents = (events["upcoming"] as num?)?.toInt() ?? 0;
    final nextEvent = events["next"] as Map?;

    final stems = (stats["stems"] as Map?) ?? {};
    final totalStems = (stems["total"] as num?)?.toInt() ?? 0;
    final completedStems = (stems["completed"] as num?)?.toInt() ?? 0;

    final chords = (stats["chords"] as Map?) ?? {};
    final analyzedChords = (chords["analyzed"] as num?)?.toInt() ?? 0;

    final topSongs = (stats["top_songs"] as List<dynamic>?) ?? [];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(14),
      children: [
        // Tarjetas de resumen rápido (2x2)
        Row(
          children: [
            Expanded(
              child: _kpiCard(
                icon: Icons.library_music_rounded,
                color: StageTheme.flameOrange,
                value: "$totalSongs",
                label: "Temas",
                sub: "$withPreview con preview",
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _kpiCard(
                icon: Icons.star_rounded,
                color: StageTheme.amberGold,
                value: avgRating > 0 ? avgRating.toStringAsFixed(1) : "—",
                label: "Valoración media",
                sub: "$totalVotes votos totales",
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _kpiCard(
                icon: Icons.celebration_rounded,
                color: StageTheme.electricGreen,
                value: "$upcomingEvents / $totalEvents",
                label: "Bolos próximos",
                sub: "$totalMembers músicos en la banda",
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _kpiCard(
                icon: Icons.tune_rounded,
                color: StageTheme.neonBlue,
                value: "$completedStems / $totalStems",
                label: "Stems listos",
                sub: "$analyzedChords análisis de acordes",
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Próximo bolo
        if (nextEvent != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: StageTheme.cardDecoration(borderColor: StageTheme.amberGold.withValues(alpha: 0.6)),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    gradient: StageTheme.goldGradient,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.event_available_rounded, color: Colors.black, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "PRÓXIMO BOLO",
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          color: StageTheme.amberGold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (nextEvent["name"] ?? "Evento").toString(),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        _formatNextDate(nextEvent["event_date"]?.toString()),
                        style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Temas por estado (barras horizontales)
        _sectionCard(
          title: "Repertorio por estado",
          icon: Icons.bar_chart_rounded,
          child: Column(
            children: [
              _statusBar("En repertorio", (byStatus["en_repertorio"] as num?)?.toInt() ?? 0, totalSongs, StageTheme.electricGreen),
              const SizedBox(height: 10),
              _statusBar("Para ensayar", (byStatus["para_ensayar"] as num?)?.toInt() ?? 0, totalSongs, StageTheme.neonBlue),
              const SizedBox(height: 10),
              _statusBar("Propuestas", (byStatus["propuesta"] as num?)?.toInt() ?? 0, totalSongs, StageTheme.amberGold),
              const SizedBox(height: 10),
              _statusBar("Descartadas", (byStatus["descartada"] as num?)?.toInt() ?? 0, totalSongs, StageTheme.textMuted),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Top 5 temas mejor valorados
        _sectionCard(
          title: "Top 5 temas mejor valorados",
          icon: Icons.emoji_events_rounded,
          child: topSongs.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    "Todavía no hay suficientes valoraciones.",
                    style: TextStyle(color: StageTheme.textMuted, fontSize: 13),
                  ),
                )
              : Column(
                  children: topSongs.take(5).toList().asMap().entries.map((entry) {
                    final idx = entry.key;
                    final song = entry.value as Map;
                    final rating = (song["average_rating"] as num?)?.toDouble() ?? 0.0;
                    final count = (song["total_votes"] as num?)?.toInt() ?? 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: idx == 0
                                  ? StageTheme.amberGold
                                  : StageTheme.surfaceElevated,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: idx == 0 ? StageTheme.amberGold : StageTheme.border,
                              ),
                            ),
                            child: Text(
                              "${idx + 1}",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: idx == 0 ? Colors.black : StageTheme.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (song["title"] ?? "").toString(),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  (song["artist"] ?? "").toString(),
                                  style: const TextStyle(color: StageTheme.textSecondary, fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    rating.toStringAsFixed(1),
                                    style: const TextStyle(
                                      color: StageTheme.amberGold,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  const Icon(Icons.star_rounded, size: 15, color: StageTheme.amberGold),
                                ],
                              ),
                              Text(
                                "$count voto${count == 1 ? '' : 's'}",
                                style: const TextStyle(color: StageTheme.textMuted, fontSize: 10),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 14),

        // Votos y propuestas por músico
        _sectionCard(
          title: "Participación por músico",
          icon: Icons.groups_rounded,
          child: perMember.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    "Sin actividad registrada aún.",
                    style: TextStyle(color: StageTheme.textMuted, fontSize: 13),
                  ),
                )
              : Column(
                  children: perMember.map((m) {
                    final map = m as Map;
                    final name = (map["name"] ?? "Músico").toString();
                    final v = (map["votes"] as num?)?.toInt() ?? 0;
                    final p = (map["proposals"] as num?)?.toInt() ?? 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: StageTheme.flameOrange.withValues(alpha: 0.18),
                            child: Text(
                              name.isNotEmpty ? name[0].toUpperCase() : "?",
                              style: const TextStyle(
                                color: StageTheme.flameOrange,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              name,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          _miniBadge("$v votos", StageTheme.amberGold),
                          const SizedBox(width: 6),
                          _miniBadge("$p prop.", StageTheme.electricGreen),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _kpiCard({
    required IconData icon,
    required Color color,
    required String value,
    required String label,
    required String sub,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: StageTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: StageTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: const TextStyle(fontSize: 11, color: StageTheme.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: StageTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: StageTheme.amberGold, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _statusBar(String label, int count, int total, Color color) {
    final pct = total > 0 ? (count / total).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, color: StageTheme.textPrimary)),
            Text(
              "$count (${(pct * 100).round()}%)",
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 8,
            backgroundColor: StageTheme.background,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _miniBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}

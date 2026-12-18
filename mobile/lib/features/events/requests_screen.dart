import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/stage_theme.dart';

class RequestsScreen extends StatefulWidget {
  final Future<void> Function(
    Map<String, dynamic> prefill,
    Future<void> Function() onSaved,
  )? onCreateEventFromBooking;

  const RequestsScreen({super.key, this.onCreateEventFromBooking});

  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<RequestsScreen> with SingleTickerProviderStateMixin {
  final ApiClient _api = ApiClient();
  late TabController _tabController;

  List<dynamic> _bookings = [];
  List<dynamic> _songRequests = [];
  bool _loadingBookings = true;
  bool _loadingSongRequests = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadBookings(), _loadSongRequests()]);
  }

  Future<void> _loadBookings() async {
    setState(() => _loadingBookings = true);
    final data = await _api.getBookings();
    if (!mounted) return;
    setState(() {
      _bookings = data;
      _loadingBookings = false;
    });
  }

  Future<void> _loadSongRequests() async {
    setState(() => _loadingSongRequests = true);
    final data = await _api.getSongRequests();
    if (!mounted) return;
    setState(() {
      _songRequests = data;
      _loadingSongRequests = false;
    });
  }

  Color _bookingStatusColor(String status) {
    switch (status) {
      case 'nuevo':
        return StageTheme.flameOrange;
      case 'contactado':
        return StageTheme.amberGold;
      case 'confirmado':
        return StageTheme.electricGreen;
      case 'descartado':
        return StageTheme.textMuted;
      default:
        return StageTheme.textSecondary;
    }
  }

  Color _songRequestStatusColor(String status) {
    switch (status) {
      case 'nueva':
        return StageTheme.flameOrange;
      case 'vista':
        return StageTheme.amberGold;
      case 'añadida':
        return StageTheme.electricGreen;
      case 'descartada':
        return StageTheme.textMuted;
      default:
        return StageTheme.textSecondary;
    }
  }

  Future<void> _changeBookingStatus(String id, String status) async {
    final ok = await _api.updateBookingStatus(id, status);
    if (!mounted) return;
    if (ok) {
      _loadBookings();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo actualizar el estado de la solicitud"),
        ),
      );
    }
  }

  Future<void> _deleteBooking(String id) async {
    final confirmed = await _confirmDelete("Eliminar solicitud", "¿Seguro que deseas eliminar esta solicitud de contratación?");
    if (confirmed != true) return;
    final ok = await _api.deleteBooking(id);
    if (!mounted) return;
    if (ok) {
      _loadBookings();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo eliminar la solicitud"),
        ),
      );
    }
  }

  Future<void> _createEventFromBooking(Map<String, dynamic> booking) async {
    final id = booking["id"]?.toString() ?? "";
    final name = (booking["name"] ?? "").toString().trim();
    final contact = (booking["contact"] ?? "").toString().trim();
    final eventDate = (booking["event_date"] ?? "").toString().trim();
    final location = (booking["location"] ?? "").toString().trim();
    final message = (booking["message"] ?? "").toString().trim();

    final notesParts = <String>[];
    if (message.isNotEmpty) notesParts.add(message);
    if (contact.isNotEmpty) notesParts.add("Contacto: $contact");

    final prefill = <String, dynamic>{
      "name": name.isNotEmpty ? "Bolo $name" : "Nuevo Bolo",
      "event_date": eventDate,
      "location": location,
      "notes": notesParts.join("\n"),
      "contact": contact,
    };

    if (widget.onCreateEventFromBooking != null) {
      await widget.onCreateEventFromBooking!(prefill, () async {
        if (id.isNotEmpty) {
          await _api.updateBookingStatus(id, 'confirmado');
          if (mounted) _loadBookings();
        }
      });
    }
  }

  Future<void> _addSongRequestToRepertoire(Map<String, dynamic> req) async {
    final id = req["id"]?.toString() ?? "";
    final title = (req["title"] ?? "").toString().trim();
    final artist = (req["artist"] ?? "").toString().trim();
    final requester = (req["requester"] ?? "").toString().trim();

    if (title.isEmpty) return;

    final proposedBy = requester.isNotEmpty ? "Público ($requester)" : "Público";
    final created = await _api.createSongProposal(
      title: title,
      artist: artist.isNotEmpty ? artist : "Desconocido",
      proposedBy: proposedBy,
    );

    if (!mounted) return;
    if (created != null) {
      if (id.isNotEmpty) {
        await _api.updateSongRequest(id, 'añadida');
      }
      _loadSongRequests();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: StageTheme.electricGreen,
          content: Text(
            "'$title' añadida al repertorio",
            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo añadir la canción al repertorio"),
        ),
      );
    }
  }

  Future<void> _changeSongRequestStatus(String id, String status) async {
    final ok = await _api.updateSongRequest(id, status);
    if (!mounted) return;
    if (ok) {
      _loadSongRequests();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo actualizar la petición"),
        ),
      );
    }
  }

  Future<void> _deleteSongRequest(String id) async {
    final confirmed = await _confirmDelete("Eliminar petición", "¿Seguro que deseas eliminar esta petición del público?");
    if (confirmed != true) return;
    final ok = await _api.deleteSongRequest(id);
    if (!mounted) return;
    if (ok) {
      _loadSongRequests();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo eliminar la petición"),
        ),
      );
    }
  }

  Future<bool?> _confirmDelete(String title, String content) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: StageTheme.surface,
        title: Text(title),
        content: Text(content),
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
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Solicitudes y Peticiones"),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: StageTheme.amberGold),
            tooltip: "Actualizar",
            onPressed: _loadAll,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: StageTheme.flameOrange,
          labelColor: StageTheme.flameOrange,
          unselectedLabelColor: StageTheme.textSecondary,
          tabs: [
            Tab(icon: const Icon(Icons.work_outline_rounded), text: "Contratación (${_bookings.length})"),
            Tab(icon: const Icon(Icons.queue_music_rounded), text: "Público (${_songRequests.length})"),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildBookingsTab(),
          _buildSongRequestsTab(),
        ],
      ),
    );
  }

  Widget _buildBookingsTab() {
    if (_loadingBookings) {
      return const Center(child: CircularProgressIndicator(color: StageTheme.flameOrange));
    }
    if (_bookings.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadBookings,
        child: ListView(
          children: const [
            SizedBox(height: 120),
            Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(Icons.inbox_outlined, size: 54, color: StageTheme.textMuted),
                    SizedBox(height: 12),
                    Text("Sin solicitudes de contratación", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text(
                      "Las peticiones enviadas desde la web de contratación aparecerán aquí.",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: StageTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadBookings,
      color: StageTheme.flameOrange,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _bookings.length,
        itemBuilder: (context, index) {
          final raw = _bookings[index];
          final booking = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
          final id = booking["id"]?.toString() ?? "";
          final name = (booking["name"] ?? "Sin nombre").toString();
          final contact = (booking["contact"] ?? "").toString();
          final eventDate = (booking["event_date"] ?? "").toString();
          final location = (booking["location"] ?? "").toString();
          final message = (booking["message"] ?? "").toString();
          final status = (booking["status"] ?? "nuevo").toString();
          final statusColor = _bookingStatusColor(status);

          return Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(14),
            decoration: StageTheme.cardDecoration(borderColor: statusColor.withValues(alpha: 0.45)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: "Cambiar estado",
                      onSelected: (newStatus) => _changeBookingStatus(id, newStatus),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'nuevo', child: Text("Nuevo")),
                        PopupMenuItem(value: 'contactado', child: Text("Contactado")),
                        PopupMenuItem(value: 'confirmado', child: Text("Confirmado")),
                        PopupMenuItem(value: 'descartado', child: Text("Descartado")),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: statusColor),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              status,
                              style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            Icon(Icons.arrow_drop_down, size: 15, color: statusColor),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (contact.isNotEmpty)
                  _infoRow(Icons.contact_phone_outlined, contact, StageTheme.amberGold),
                if (eventDate.isNotEmpty)
                  _infoRow(Icons.calendar_today_outlined, eventDate, StageTheme.electricGreen),
                if (location.isNotEmpty)
                  _infoRow(Icons.place_outlined, location, StageTheme.textSecondary),
                if (message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: StageTheme.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: StageTheme.border),
                    ),
                    child: Text(
                      message,
                      style: const TextStyle(fontSize: 13, color: StageTheme.textPrimary, height: 1.35),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.event_available_rounded, size: 18),
                        label: const Text("Crear evento", style: TextStyle(fontSize: 13)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: StageTheme.flameOrange,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40),
                        ),
                        onPressed: () => _createEventFromBooking(booking),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: StageTheme.alertRed),
                      tooltip: "Eliminar solicitud",
                      onPressed: () => _deleteBooking(id),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSongRequestsTab() {
    if (_loadingSongRequests) {
      return const Center(child: CircularProgressIndicator(color: StageTheme.flameOrange));
    }
    if (_songRequests.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadSongRequests,
        child: ListView(
          children: const [
            SizedBox(height: 120),
            Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(Icons.music_note_outlined, size: 54, color: StageTheme.textMuted),
                    SizedBox(height: 12),
                    Text("Sin peticiones del público", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text(
                      "Las canciones que pida el público desde el QR de cada bolo aparecerán aquí.",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: StageTheme.textSecondary, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadSongRequests,
      color: StageTheme.flameOrange,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _songRequests.length,
        itemBuilder: (context, index) {
          final raw = _songRequests[index];
          final req = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
          final id = req["id"]?.toString() ?? "";
          final title = (req["title"] ?? "Sin título").toString();
          final artist = (req["artist"] ?? "").toString();
          final requester = (req["requester"] ?? "").toString();
          final eventId = (req["event_id"] ?? "").toString();
          final status = (req["status"] ?? "nueva").toString();
          final statusColor = _songRequestStatusColor(status);

          return Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(14),
            decoration: StageTheme.cardDecoration(borderColor: statusColor.withValues(alpha: 0.45)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          if (artist.isNotEmpty)
                            Text(artist, style: const TextStyle(color: StageTheme.textSecondary, fontSize: 13)),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: "Cambiar estado",
                      onSelected: (newStatus) => _changeSongRequestStatus(id, newStatus),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'nueva', child: Text("Nueva")),
                        PopupMenuItem(value: 'vista', child: Text("Vista")),
                        PopupMenuItem(value: 'añadida', child: Text("Añadida")),
                        PopupMenuItem(value: 'descartada', child: Text("Descartada")),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: statusColor),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              status,
                              style: TextStyle(color: statusColor, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            Icon(Icons.arrow_drop_down, size: 15, color: statusColor),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (requester.isNotEmpty)
                  _infoRow(Icons.person_outline, "Pedida por: $requester", StageTheme.amberGold),
                if (eventId.isNotEmpty)
                  _infoRow(Icons.celebration_outlined, "Evento: $eventId", StageTheme.textMuted),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: const Text("Añadir al repertorio", style: TextStyle(fontSize: 13)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: StageTheme.electricGreen,
                          side: const BorderSide(color: StageTheme.electricGreen),
                          minimumSize: const Size(0, 40),
                        ),
                        onPressed: status == 'añadida' ? null : () => _addSongRequestToRepertoire(req),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: StageTheme.alertRed),
                      tooltip: "Eliminar petición",
                      onPressed: () => _deleteSongRequest(id),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _infoRow(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: color),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/stage_theme.dart';

class AvailabilityScreen extends StatefulWidget {
  const AvailabilityScreen({super.key});

  @override
  State<AvailabilityScreen> createState() => _AvailabilityScreenState();
}

class _AvailabilityScreenState extends State<AvailabilityScreen> {
  final ApiClient _api = ApiClient();
  final TextEditingController _noteCtrl = TextEditingController();

  List<dynamic> _blocks = [];
  List<dynamic> _events = [];
  bool _isLoading = true;
  bool _hasError = false;
  bool _saving = false;

  DateTime _dateFrom = DateTime.now();
  DateTime? _dateTo;
  String _status = 'ocupado';

  @override
  void initState() {
    super.initState();
    _loadAvailability();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAvailability() async {
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    final data = await _api.getAvailability();
    if (!mounted) return;
    if (data == null) {
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
      return;
    }
    setState(() {
      _blocks = (data["blocks"] as List<dynamic>?) ?? [];
      _events = (data["events"] as List<dynamic>?) ?? [];
      _isLoading = false;
    });
  }

  String _isoDate(DateTime dt) => DateFormat('yyyy-MM-dd').format(dt);
  String _displayDate(DateTime dt) => DateFormat('dd/MM/yyyy').format(dt);

  Future<void> _pickDateFrom() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateFrom,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked == null) return;
    setState(() {
      _dateFrom = picked;
      if (_dateTo != null && _dateTo!.isBefore(_dateFrom)) {
        _dateTo = _dateFrom;
      }
    });
  }

  Future<void> _pickDateTo() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dateTo ?? _dateFrom,
      firstDate: _dateFrom,
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked == null) return;
    setState(() => _dateTo = picked);
  }

  Future<void> _addBlock() async {
    if (_saving) return;
    setState(() => _saving = true);
    final ok = await _api.addAvailabilityBlock(
      dateFrom: _isoDate(_dateFrom),
      dateTo: _dateTo != null ? _isoDate(_dateTo!) : null,
      status: _status,
      note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _noteCtrl.clear();
      setState(() => _dateTo = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.electricGreen,
          content: Text("Bloque de disponibilidad añadido", style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
        ),
      );
      _loadAvailability();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo guardar el bloque. Comprueba la conexión."),
        ),
      );
    }
  }

  Future<void> _deleteBlock(String id) async {
    final ok = await _api.deleteAvailabilityBlock(id);
    if (!mounted) return;
    if (ok) {
      _loadAvailability();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: StageTheme.alertRed,
          content: Text("No se pudo eliminar el bloque"),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Disponibilidad de la Banda"),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: StageTheme.amberGold),
            tooltip: "Actualizar",
            onPressed: _isLoading ? null : _loadAvailability,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: StageTheme.flameOrange))
          : _hasError
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.event_busy, size: 54, color: StageTheme.textMuted),
                      const SizedBox(height: 12),
                      const Text("No se pudo cargar la disponibilidad", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text("Reintentar"),
                        onPressed: _loadAvailability,
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadAvailability,
                  color: StageTheme.flameOrange,
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      // Formulario para añadir bloque
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: StageTheme.cardDecoration(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.add_circle_outline, color: StageTheme.amberGold, size: 20),
                                SizedBox(width: 8),
                                Text("Añadir bloque de fechas", style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(Icons.date_range, size: 16),
                                    label: Text("Desde: ${_displayDate(_dateFrom)}", style: const TextStyle(fontSize: 12)),
                                    onPressed: _pickDateFrom,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(Icons.event, size: 16),
                                    label: Text(
                                      _dateTo != null ? "Hasta: ${_displayDate(_dateTo!)}" : "Hasta (opcional)",
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    onPressed: _pickDateTo,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                ChoiceChip(
                                  label: const Text("Ocupado"),
                                  selected: _status == 'ocupado',
                                  selectedColor: StageTheme.alertRed.withValues(alpha: 0.25),
                                  labelStyle: TextStyle(
                                    color: _status == 'ocupado' ? StageTheme.alertRed : StageTheme.textSecondary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  onSelected: (_) => setState(() => _status = 'ocupado'),
                                ),
                                const SizedBox(width: 8),
                                ChoiceChip(
                                  label: const Text("Libre"),
                                  selected: _status == 'libre',
                                  selectedColor: StageTheme.electricGreen.withValues(alpha: 0.25),
                                  labelStyle: TextStyle(
                                    color: _status == 'libre' ? StageTheme.electricGreen : StageTheme.textSecondary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  onSelected: (_) => setState(() => _status = 'libre'),
                                ),
                                const Spacer(),
                                if (_dateTo != null)
                                  TextButton(
                                    onPressed: () => setState(() => _dateTo = null),
                                    child: const Text("Un solo día", style: TextStyle(fontSize: 12)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _noteCtrl,
                              decoration: const InputDecoration(
                                labelText: "Nota (opcional)",
                                hintText: "Ej: Vacaciones, viaje de trabajo, disponible tarde...",
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                icon: _saving
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.save_rounded, size: 18),
                                label: const Text("Guardar bloque"),
                                onPressed: _saving ? null : _addBlock,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Lista de bloques
                      Text(
                        "Bloques registrados (${_blocks.length})",
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (_blocks.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: StageTheme.cardDecoration(),
                          child: const Text(
                            "No hay bloques de disponibilidad registrados.",
                            textAlign: TextAlign.center,
                            style: TextStyle(color: StageTheme.textMuted, fontSize: 13),
                          ),
                        )
                      else
                        ..._blocks.map((raw) {
                          final b = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
                          final id = b["id"]?.toString() ?? "";
                          final dateFrom = (b["date_from"] ?? "").toString();
                          final dateTo = (b["date_to"] ?? "").toString();
                          final status = (b["status"] ?? "ocupado").toString();
                          final note = (b["note"] ?? "").toString();
                          final isFree = status.toLowerCase() == 'libre';
                          final color = isFree ? StageTheme.electricGreen : StageTheme.alertRed;
                          final range = (dateTo.isNotEmpty && dateTo != dateFrom) ? "$dateFrom – $dateTo" : dateFrom;

                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: StageTheme.cardDecoration(borderColor: color.withValues(alpha: 0.4)),
                            child: Row(
                              children: [
                                Icon(isFree ? Icons.check_circle_outline : Icons.block, color: color, size: 22),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(range, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: color.withValues(alpha: 0.16),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              status,
                                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: color),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (note.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 3),
                                          child: Text(note, style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary)),
                                        ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: StageTheme.alertRed, size: 20),
                                  tooltip: "Eliminar bloque",
                                  onPressed: () => _deleteBlock(id),
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 18),

                      // Eventos próximos
                      Text(
                        "Eventos próximos (${_events.length})",
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (_events.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: StageTheme.cardDecoration(),
                          child: const Text(
                            "No hay eventos próximos en agenda.",
                            textAlign: TextAlign.center,
                            style: TextStyle(color: StageTheme.textMuted, fontSize: 13),
                          ),
                        )
                      else
                        ..._events.map((raw) {
                          final e = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
                          final name = (e["name"] ?? "Evento").toString();
                          final date = (e["event_date"] ?? "").toString();
                          final location = (e["location"] ?? "").toString();
                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: StageTheme.cardDecoration(borderColor: StageTheme.amberGold.withValues(alpha: 0.4)),
                            child: Row(
                              children: [
                                const Icon(Icons.celebration_rounded, color: StageTheme.amberGold, size: 22),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                      Text(
                                        [date, location].where((s) => s.isNotEmpty).join(" · "),
                                        style: const TextStyle(fontSize: 12, color: StageTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
    );
  }
}

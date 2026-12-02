import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/current_user_profile.dart';
import '../../services/social_service.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';

/// Abre el formulario de creación. Devuelve el planId creado (o null).
/// [type] = 'user_plan' (emoji) | 'provider_event' (portada + precio).
Future<String?> showCreatePlanSheet(
  BuildContext context, {
  required String userId,
  required String type,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CreatePlanSheet(userId: userId, type: type),
  );
}

class _CreatePlanSheet extends StatefulWidget {
  final String userId;
  final String type;
  const _CreatePlanSheet({required this.userId, required this.type});

  @override
  State<_CreatePlanSheet> createState() => _CreatePlanSheetState();
}

class _CreatePlanSheetState extends State<_CreatePlanSheet> {
  static const List<String> _quickEmojis = [
    '🎉',
    '⛰️',
    '🏖️',
    '🍻',
    '🏃',
    '🎶',
    '☕',
    '💃',
    '🍕',
    '🎨',
    '🎟️',
    '🎲',
    '👽',
    '🗿'
  ];

  final SocialService _service = SocialService();

  // Controladores para Plan de Usuario
  final TextEditingController _title = TextEditingController();
  final TextEditingController _desc = TextEditingController();
  final TextEditingController _emoji = TextEditingController(text: '🎉');

  // Variables para Evento de Proveedor
  String? _selectedDestinationId;
  Map<String, dynamic>? _selectedDestinationData;

  DateTime? _date;
  bool _saving = false;

  bool get _isEvent => widget.type == 'provider_event';

  @override
  void initState() {
    super.initState();
    CurrentUserProfile.ensureLoaded(widget.userId);
    for (final c in [_title, _desc, _emoji]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _emoji.dispose();
    super.dispose();
  }

  // Extrae el precio mínimo de los paquetes del destino seleccionado
  double _getMinPrice(Map<String, dynamic> data) {
    final raw = data['paquetes'];
    if (raw is! List) return 0.0;
    final prices =
        raw.whereType<Map>().where((p) => p['precio'] != null).map<double>((p) {
      final v = p['precio'];
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString()) ?? 0.0;
    }).toList();
    if (prices.isEmpty) return 0.0;
    return prices.reduce((a, b) => a < b ? a : b);
  }

  // Extrae la imagen de portada
  String _getCoverImage(Map<String, dynamic> data) {
    final imgs = data['imagenes'];
    if (imgs is List && imgs.isNotEmpty) return imgs[0].toString();
    final img = data['imagen'];
    if (img is List && img.isNotEmpty) return img[0].toString();
    if (img is String) return img;
    return '';
  }

  String? get _error {
    if (_date == null) return 'Elige fecha y hora';
    if (_date!.isBefore(DateTime.now())) return 'La fecha debe ser futura';

    if (_isEvent) {
      if (_selectedDestinationId == null || _selectedDestinationData == null) {
        return 'Selecciona un destino para tu evento';
      }
    } else {
      if (_title.text.trim().length < 3) {
        return 'Escribe un título (mín. 3 letras)';
      }
      if (_emoji.text.trim().isEmpty) return 'Elige un emoji';
    }

    return null;
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date ?? now.add(const Duration(days: 1)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 730)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: BiqoeColors.primary,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (d == null || !mounted) return;

    final t = await showTimePicker(
      context: context,
      initialTime:
          TimeOfDay.fromDateTime(_date ?? now.add(const Duration(hours: 3))),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: BiqoeColors.primary,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (t == null || !mounted) return;

    setState(() => _date = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _submit() async {
    if (_error != null || _saving) return;
    setState(() => _saving = true);

    try {
      await CurrentUserProfile.ensureLoaded(widget.userId);
      final me = CurrentUserProfile.data.value;
      final fullName = userFullName(me) ?? 'Viajero';

      // Variables a enviar a Firestore
      String finalTitle;
      String? finalEmoji;
      String? finalCoverImage;
      double finalPrice = 0.0;
      String finalDescription;

      if (_isEvent) {
        // Datos automáticos del evento comercial
        finalTitle = _selectedDestinationData!['nombre'] ?? 'Evento especial';
        finalCoverImage = _getCoverImage(_selectedDestinationData!);
        finalPrice = _getMinPrice(_selectedDestinationData!);
        finalDescription = _desc.text.trim().isEmpty
            ? "Únete a esta experiencia oficial."
            : _desc.text.trim();
      } else {
        // Datos del plan de usuario
        finalTitle = _title.text.trim();
        finalEmoji = _emoji.text.trim();
        finalDescription = _desc.text.trim();
      }

      final id = await _service.createPlan(
        type: widget.type,
        creatorId: widget.userId,
        creatorName: _isEvent ? fullName : publicDisplayName(fullName),
        creatorImage: userPhoto(me),
        title: finalTitle,
        description: finalDescription,
        date: _date!,
        maxAttendees:
            0, // Eliminamos la restricción de cupos para planes sociales
        emoji: finalEmoji,
        coverImage: finalCoverImage,
        price: finalPrice,
      );

      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      debugPrint('createPlan error: $e');
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('No se pudo crear. Inténtalo de nuevo.')));
      }
    }
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.poppins(color: Colors.grey[400], fontSize: 14),
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(t,
            style: GoogleFonts.poppins(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: BiqoeColors.primary)),
      );

  // Widget auxiliar para construir cada botón de emoji
  Widget _buildEmojiBtn(String e) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _emoji.text = e),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _emoji.text == e
                ? BiqoeColors.primary.withValues(alpha: 0.1)
                : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color:
                    _emoji.text == e ? BiqoeColors.primary : Colors.transparent,
                width: 1.6),
          ),
          child: Text(e, style: const TextStyle(fontSize: 24)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final err = _error;

    // Dividimos la lista de emojis a la mitad para las dos filas
    final halfLength = (_quickEmojis.length / 2).ceil();
    final firstRowEmojis = _quickEmojis.take(halfLength).toList();
    final secondRowEmojis = _quickEmojis.skip(halfLength).toList();

    return Container(
      margin: const EdgeInsets.only(top: 40),
      decoration: const BoxDecoration(
        color: BiqoeColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // --- HEADER Y BOTÓN CERRAR ---
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isEvent ? 'Nuevo evento' : 'Nuevo plan',
                        style: GoogleFonts.poppins(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: BiqoeColors.primary,
                        ),
                      ),
                      Text(
                        _isEvent
                            ? 'Lanza una fecha especial para tus destinos.'
                            : 'Propón algo y disfruta con más personas',
                        style: GoogleFonts.poppins(
                            color: Colors.grey[600], fontSize: 12),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade200,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close_rounded,
                        color: Colors.black54, size: 20),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // --- UI PARA EVENTO DE PROVEEDOR ---
            if (_isEvent) ...[
              _label('Selecciona una actividad de tu catálogo'),
              FutureBuilder<QuerySnapshot>(
                future: FirebaseFirestore.instance
                    .collection('destinos')
                    .where('supplierId', isEqualTo: widget.userId)
                    .where('status', isEqualTo: 'active')
                    .get(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Center(
                          child: CircularProgressIndicator(
                              color: BiqoeColors.primary)),
                    );
                  }

                  if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        "No tienes actividades activas en tu catálogo. Debes crear una primero para poder organizar un evento.",
                        style: GoogleFonts.poppins(
                            fontSize: 12, color: Colors.orange[800]),
                      ),
                    );
                  }

                  List<DropdownMenuItem<String>> items = [];
                  for (var doc in snapshot.data!.docs) {
                    final d = doc.data() as Map<String, dynamic>;
                    items.add(DropdownMenuItem(
                      value: doc.id,
                      child: Text(d['nombre'] ?? 'Actividad sin nombre',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(fontSize: 14)),
                    ));
                  }

                  return DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: _dec('Elige tu actividad...'),
                    initialValue: _selectedDestinationId,
                    items: items,
                    onChanged: (val) {
                      setState(() {
                        _selectedDestinationId = val;
                        _selectedDestinationData = snapshot.data!.docs
                            .firstWhere((d) => d.id == val)
                            .data() as Map<String, dynamic>;
                      });
                    },
                  );
                },
              ),
              if (_selectedDestinationData != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: CachedNetworkImage(
                          imageUrl: _getCoverImage(_selectedDestinationData!),
                          width: 60,
                          height: 60,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => Container(
                            width: 60,
                            height: 60,
                            color: Colors.grey[200],
                            child: const Icon(Icons.image, color: Colors.grey),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          "Los detalles e imágenes se cargarán automáticamente en el chat.",
                          style: GoogleFonts.poppins(
                              fontSize: 11, color: Colors.grey[600]),
                        ),
                      )
                    ],
                  ),
                ),
            ],

            // --- UI PARA PLAN DE USUARIO ---
            if (!_isEvent) ...[
              _label('Elige un emoji'),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                clipBehavior: Clip.none,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children:
                          firstRowEmojis.map((e) => _buildEmojiBtn(e)).toList(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: secondRowEmojis
                          .map((e) => _buildEmojiBtn(e))
                          .toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _emoji,
                style: const TextStyle(fontSize: 22),
                decoration: _dec('…o escribe/pega cualquier emoji'),
                onChanged: (v) {
                  final first = v.characters.take(1).toString();
                  if (first != v) {
                    _emoji.value = TextEditingValue(
                      text: first,
                      selection: TextSelection.collapsed(offset: first.length),
                    );
                  }
                },
              ),
              _label('Título'),
              TextField(
                controller: _title,
                maxLength: 60,
                textCapitalization: TextCapitalization.sentences,
                style: GoogleFonts.poppins(fontSize: 15),
                decoration:
                    _dec('Ej: Subir al Ávila').copyWith(counterText: ''),
              ),
            ],

            // --- FECHA Y DESCRIPCIÓN COMUNES ---
            _label('Fecha y hora'),
            GestureDetector(
              onTap: _pickDateTime,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16)),
                child: Row(
                  children: [
                    const Icon(Icons.event_rounded, color: BiqoeColors.primary),
                    const SizedBox(width: 12),
                    Text(
                      _date == null
                          ? 'Elegir fecha y hora'
                          : formatPlanDate(_date!),
                      style: GoogleFonts.poppins(
                          fontSize: 14.5,
                          fontWeight: _date == null
                              ? FontWeight.normal
                              : FontWeight.w600,
                          color: _date == null
                              ? Colors.grey[400]
                              : BiqoeColors.primary),
                    ),
                  ],
                ),
              ),
            ),

            _label('Descripción (opcional)'),
            TextField(
              controller: _desc,
              maxLines: 4,
              maxLength: 400,
              textCapitalization: TextCapitalization.sentences,
              style: GoogleFonts.poppins(fontSize: 14),
              decoration: _dec(_isEvent
                  ? 'Agrega un mensaje para los asistentes a esta fecha...'
                  : 'Cuéntale al grupo de qué va...'),
            ),

            const SizedBox(height: 20),

            if (err != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 15),
                child: Text(err,
                    style: GoogleFonts.poppins(
                        color: const Color.fromARGB(255, 131, 130, 130),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500)),
              ),

            // --- BOTÓN LIMPIO Y MINIMALISTA ---
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: BiqoeColors.primary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: err == null && !_saving ? _submit : null,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2.5))
                    : Text(
                        _isEvent ? 'Publicar evento' : 'Crear plan',
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

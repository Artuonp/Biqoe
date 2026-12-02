import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../widgets/biqoe_ui.dart';

/// Resumen mínimo de un destino del catálogo (colección 'destinos').
class DestinationMini {
  final String id;
  final String name;
  final String image;
  final String location;
  final double minPrice;
  final String currency;

  const DestinationMini({
    required this.id,
    required this.name,
    required this.image,
    required this.location,
    required this.minPrice,
    required this.currency,
  });

  factory DestinationMini.fromDoc(String id, Map<String, dynamic> data) {
    // Mismas reglas de extracción de imagen que SavedDestinationsScreen.
    String image = '';
    try {
      final imgs = data['imagenes'];
      if (imgs is List && imgs.isNotEmpty) {
        image = imgs.first.toString().trim();
      }
      if (image.isEmpty && data['imagen'] != null) {
        final raw = data['imagen'];
        if (raw is List && raw.isNotEmpty) {
          image = raw.first.toString().trim();
        } else if (raw is String) {
          final cleaned = raw
              .replaceAll('[', '')
              .replaceAll(']', '')
              .replaceAll('"', '')
              .replaceAll("'", '');
          image = cleaned.split(',').first.trim();
        }
      }
    } catch (_) {}

    double minPrice = 0;
    final paquetes = data['paquetes'];
    if (paquetes is List) {
      final prices = paquetes
          .where((p) => p is Map && p['precio'] is num)
          .map<double>((p) => (p['precio'] as num).toDouble())
          .toList();
      if (prices.isNotEmpty) {
        minPrice = prices.reduce((a, b) => a < b ? a : b);
      }
    }

    return DestinationMini(
      id: id,
      name: (data['nombre'] ?? 'Sin nombre').toString(),
      image: image,
      location: (data['ubicacion'] ?? '').toString(),
      minPrice: minPrice,
      currency: data['divisa']?.toString() == 'eur' ? '€' : '\$',
    );
  }

  String get priceLabel =>
      minPrice <= 0 ? 'Consultar' : 'Desde $currency${minPrice.toStringAsFixed(minPrice % 1 == 0 ? 0 : 2)}';

  /// Caché de sesión para el banner de "destino fijado".
  static final Map<String, DestinationMini?> _byId = {};

  static Future<DestinationMini?> fetch(String id) async {
    if (_byId.containsKey(id)) return _byId[id];
    try {
      final doc =
          await FirebaseFirestore.instance.collection('destinos').doc(id).get();
      final mini = doc.exists ? DestinationMini.fromDoc(doc.id, doc.data()!) : null;
      _byId[id] = mini;
      return mini;
    } catch (_) {
      return null;
    }
  }
}

/// Abre el catálogo de Biqoe en un bottom sheet y devuelve el destino elegido.
Future<DestinationMini?> showCatalogPicker(BuildContext context) {
  return showModalBottomSheet<DestinationMini>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _CatalogPickerSheet(),
  );
}

class _CatalogPickerSheet extends StatefulWidget {
  const _CatalogPickerSheet();

  @override
  State<_CatalogPickerSheet> createState() => _CatalogPickerSheetState();
}

class _CatalogPickerSheetState extends State<_CatalogPickerSheet> {
  // Caché en memoria: abrir el selector varias veces no repite lecturas.
  static List<DestinationMini>? _cache;
  static DateTime? _cacheTime;

  final TextEditingController _search = TextEditingController();
  List<DestinationMini> _all = [];
  bool _loading = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _load();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final fresh = _cache != null &&
        _cacheTime != null &&
        DateTime.now().difference(_cacheTime!) < const Duration(minutes: 10);
    if (fresh) {
      setState(() {
        _all = _cache!;
        _loading = false;
      });
      return;
    }
    try {
      final snap =
          await FirebaseFirestore.instance.collection('destinos').limit(100).get();
      final list = snap.docs
          .map((d) => DestinationMini.fromDoc(d.id, d.data()))
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _cache = list;
      _cacheTime = DateTime.now();
      if (mounted) {
        setState(() {
          _all = list;
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('Catálogo error: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final items = q.isEmpty
        ? _all
        : _all
            .where((d) =>
                d.name.toLowerCase().contains(q) ||
                d.location.toLowerCase().contains(q))
            .toList();

    return Container(
      margin: const EdgeInsets.only(top: 60),
      decoration: const BoxDecoration(
        color: BiqoeColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        children: [
          const SizedBox(height: 14),
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text('Sugiere un destino al grupo',
                      style: GoogleFonts.poppins(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: BiqoeColors.primary)),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Container(
              height: 50,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                boxShadow: kSoftShadow,
              ),
              child: TextField(
                controller: _search,
                style: GoogleFonts.poppins(fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Buscar en el catálogo',
                  hintStyle: GoogleFonts.poppins(
                      color: Colors.grey[400], fontSize: 14),
                  prefixIcon: Icon(Icons.search_rounded, color: Colors.grey[400]),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: BiqoeColors.primary))
                : _error
                    ? const EmptyState(
                        emoji: '😕',
                        title: 'No pudimos cargar el catálogo',
                        subtitle: 'Revisa tu conexión e inténtalo de nuevo.')
                    : items.isEmpty
                        ? const EmptyState(
                            emoji: '🔎',
                            title: 'Sin resultados',
                            subtitle: 'Prueba con otro nombre o ubicación.')
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                            itemCount: items.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, i) {
                              final d = items[i];
                              return Material(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(20),
                                  onTap: () => Navigator.pop(context, d),
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(14),
                                          child: SizedBox(
                                            width: 68,
                                            height: 68,
                                            child: d.image.isNotEmpty
                                                ? CachedNetworkImage(
                                                    imageUrl: d.image,
                                                    fit: BoxFit.cover,
                                                    errorWidget: (c, u, e) =>
                                                        Container(
                                                            color:
                                                                Colors.grey[200]),
                                                  )
                                                : Container(
                                                    color: Colors.grey[200]),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(d.name,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: GoogleFonts.poppins(
                                                      fontWeight: FontWeight.w600,
                                                      fontSize: 14,
                                                      color: BiqoeColors.text)),
                                              if (d.location.isNotEmpty)
                                                Text(d.location,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: GoogleFonts.poppins(
                                                        fontSize: 12,
                                                        color: Colors.grey[500])),
                                              const SizedBox(height: 2),
                                              Text(d.priceLabel,
                                                  style: GoogleFonts.poppins(
                                                      fontSize: 12.5,
                                                      fontWeight: FontWeight.w600,
                                                      color: BiqoeColors.accent)),
                                            ],
                                          ),
                                        ),
                                        const Icon(Icons.add_circle_outline_rounded,
                                            color: BiqoeColors.primary),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

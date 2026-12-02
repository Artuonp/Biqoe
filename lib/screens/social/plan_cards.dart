import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../utils/profile_utils.dart';
import '../../widgets/avatar_stack.dart';
import '../../widgets/biqoe_ui.dart';

String _priceLabel(dynamic raw) {
  final price = (raw as num?)?.toDouble() ?? 0;
  if (price <= 0) return 'Gratis';
  return '\$${price.toStringAsFixed(price % 1 == 0 ? 0 : 2)}';
}

int _total(Map<String, dynamic> d) =>
    (d['membersCount'] as num?)?.toInt() ??
    (d['members'] as List?)?.length ??
    0;

/// Card de EVENTO (proveedores): foto de fondo oscurecida con degradado.
class EventCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;

  const EventCard({super.key, required this.data, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final title = (data['title'] ?? '').toString();
    final cover = (data['coverImage'] ?? '').toString();
    final date = toDateTime(data['date']);
    final max = (data['maxAttendees'] as num?)?.toInt() ?? 0;
    final total = _total(data);

    return Container(
      height: 218,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        boxShadow: kSoftShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Material(
          color: BiqoeColors.primary,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cover.isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: cover,
                    fit: BoxFit.cover,
                    placeholder: (c, u) =>
                        Container(color: BiqoeColors.primary),
                    errorWidget: (c, u, e) =>
                        Container(color: BiqoeColors.primary),
                  ),
                // Degradado para que el texto blanco siempre contraste.
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.fromRGBO(0, 0, 0, 0.12),
                        Color.fromRGBO(0, 0, 0, 0.30),
                        Color.fromRGBO(8, 22, 34, 0.88),
                      ],
                      stops: [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
                Positioned(
                  top: 14,
                  left: 14,
                  child: _Pill(
                    text: 'EVENTO',
                    background: Colors.white.withValues(alpha: 0.2),
                    foreground: Colors.white,
                  ),
                ),
                Positioned(
                  top: 14,
                  right: 14,
                  child: _Pill(
                    text: _priceLabel(data['price']),
                    background: BiqoeColors.accent,
                    foreground: Colors.white,
                  ),
                ),
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 16,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 19,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded,
                              color: Colors.white70, size: 14),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              date == null
                                  ? 'Fecha por confirmar'
                                  : formatPlanDate(date),
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                  color: Colors.white70, fontSize: 12.5),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          AvatarStack(
                            profiles: previewProfiles(data),
                            total: total,
                            size: 30,
                            borderColor: Colors.white,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              max > 0
                                  ? '$total/$max asistentes'
                                  : '$total asistente(s)',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Card de PLAN (usuarios): compacta, sin foto, con emoji grande.
class PlanCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;

  const PlanCard({super.key, required this.data, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final title = (data['title'] ?? '').toString();
    final emoji = (data['emoji'] ?? '🎉').toString();
    final date = toDateTime(data['date']);
    final max = (data['maxAttendees'] as num?)?.toInt() ?? 0;
    final total = _total(data);
    final full = max > 0 && total >= max;
    final creatorName = (data['creatorName'] ?? '').toString();
    final creatorImage = (data['creatorImage'] ?? '').toString();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: kSoftShadow,
        border: Border.all(color: Colors.white.withValues(alpha: 0.7)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(26),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 66,
                      height: 66,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: BiqoeColors.softBlue,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Text(emoji, style: const TextStyle(fontSize: 36)),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                              color: BiqoeColors.primary,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Icon(Icons.calendar_today_rounded,
                                  size: 13, color: Colors.grey[500]),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  date == null
                                      ? 'Fecha por confirmar'
                                      : formatPlanDate(date),
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.poppins(
                                      fontSize: 12.5, color: Colors.grey[600]),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    AvatarStack(
                      profiles: previewProfiles(data),
                      total: total,
                      size: 28,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        max > 0
                            ? '$total/$max asistentes${full ? ' · Completo' : ''}'
                            : '$total asistente(s)',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: full ? BiqoeColors.danger : Colors.grey[700],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Organiza ${publicDisplayName(creatorName)}',
                      child: BiqoeAvatar(
                        imageUrl: creatorImage,
                        name: creatorName,
                        size: 32,
                        borderColor: BiqoeColors.accent,
                        borderWidth: 2,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color background;
  final Color foreground;
  const _Pill(
      {required this.text, required this.background, required this.foreground});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: GoogleFonts.poppins(
          color: foreground,
          fontWeight: FontWeight.bold,
          fontSize: 11.5,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

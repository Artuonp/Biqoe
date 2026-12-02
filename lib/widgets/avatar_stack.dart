import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../utils/profile_utils.dart';
import 'biqoe_ui.dart';

/// Avatar circular con foto o inicial.
class BiqoeAvatar extends StatelessWidget {
  final String imageUrl;
  final String name;
  final double size;
  final Color borderColor;
  final double borderWidth;

  const BiqoeAvatar({
    super.key,
    required this.imageUrl,
    required this.name,
    this.size = 40,
    this.borderColor = Colors.white,
    this.borderWidth = 2,
  });

  @override
  Widget build(BuildContext context) {
    final initial = Container(
      color: BiqoeColors.softBlue,
      alignment: Alignment.center,
      child: Text(
        initialOf(name),
        style: GoogleFonts.poppins(
          color: BiqoeColors.primary,
          fontWeight: FontWeight.bold,
          fontSize: size * 0.42,
        ),
      ),
    );

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: ClipOval(
        child: imageUrl.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: imageUrl,
                fit: BoxFit.cover,
                placeholder: (c, u) => Container(color: Colors.grey[100]),
                errorWidget: (c, u, e) => initial,
              )
            : initial,
      ),
    );
  }
}

/// Burbujas superpuestas: (A)(B)(C)(+5)
/// [profiles] = lista de {'n': nombre, 'i': imagen}, [total] = asistentes.
class AvatarStack extends StatelessWidget {
  final List<Map<String, dynamic>> profiles;
  final int total;
  final double size;
  final Color borderColor;

  const AvatarStack({
    super.key,
    required this.profiles,
    required this.total,
    this.size = 30,
    this.borderColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final shown = profiles.take(3).toList();
    final extra = total - shown.length;
    final items = shown.length + (extra > 0 ? 1 : 0);
    if (items == 0) return SizedBox(height: size);

    final step = size * 0.68;
    final width = size + (items - 1) * step;

    return SizedBox(
      width: width,
      height: size,
      child: Stack(
        children: [
          for (int i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: BiqoeAvatar(
                imageUrl: (shown[i]['i'] ?? '').toString(),
                name: (shown[i]['n'] ?? '').toString(),
                size: size,
                borderColor: borderColor,
              ),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * step,
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  shape: BoxShape.circle,
                  border: Border.all(color: borderColor, width: 2),
                ),
                child: Text(
                  '+$extra',
                  style: GoogleFonts.poppins(
                    fontSize: size * 0.36,
                    fontWeight: FontWeight.bold,
                    color: BiqoeColors.primary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Imagen rellenando su contenedor (para tarjetas con foto cuadrada).
class BiqoeAvatarSquare extends StatelessWidget {
  final String url;
  const BiqoeAvatarSquare({super.key, required this.url});

  @override
  Widget build(BuildContext context) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorWidget: (c, u, e) => Container(color: BiqoeColors.softBlue),
      );
}

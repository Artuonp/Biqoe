import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/current_user_profile.dart';
import '../utils/profile_utils.dart';
import 'avatar_stack.dart';
import 'biqoe_ui.dart';

/// Burbuja de perfil (arriba a la derecha). Al tocarla abre Configuración,
/// que contiene la Card del perfil público y los Guardados.
class ProfileBubble extends StatelessWidget {
  final double size;
  const ProfileBubble({super.key, this.size = 42});

  @override
  Widget build(BuildContext context) {
    final uid = biqoeSafeUid();
    // Idempotente: solo lee Firestore la primera vez por usuario.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => CurrentUserProfile.ensureLoaded(uid));

    return ValueListenableBuilder<Map<String, dynamic>?>(
      valueListenable: CurrentUserProfile.data,
      builder: (context, data, _) {
        final user = biqoeSafeUser();
        final isGuest = user == null || user.isAnonymous;
        String image = userPhoto(data);
        if (image.isEmpty) image = user?.photoURL ?? '';
        final name = userFullName(data) ?? user?.displayName ?? '';

        return Tooltip(
          message: 'Mi perfil y configuración',
          child: GestureDetector(
            onTap: () => context.push('/settings'),
            child: Container(
              width: size,
              height: size,
              padding: const EdgeInsets.all(2.5),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: kBiqoeGradient,
              ),
              child: isGuest
                  ? Container(
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.person_outline_rounded,
                          color: BiqoeColors.primary, size: 22),
                    )
                  : BiqoeAvatar(
                      imageUrl: image,
                      name: name,
                      size: size - 5,
                      borderColor: Colors.white,
                      borderWidth: 2,
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// AppBar reutilizable con la burbuja de perfil a la derecha.
class GlobalAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final bool centerTitle;
  final Color backgroundColor;

  const GlobalAppBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.bottom,
    this.centerTitle = false,
    this.backgroundColor = Colors.white,
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(kToolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: backgroundColor,
      elevation: 0,
      scrolledUnderElevation: 0,
      automaticallyImplyLeading: false,
      centerTitle: centerTitle,
      title: Text(
        title,
        style: const TextStyle(
          fontFamily: 'Poppins',
          color: BiqoeColors.primary,
          fontWeight: FontWeight.bold,
          fontSize: 22,
        ),
      ),
      actions: [
        ...actions,
        const Padding(
          padding: EdgeInsets.only(right: 16, left: 4),
          child: Center(child: ProfileBubble()),
        ),
      ],
      bottom: bottom,
    );
  }
}

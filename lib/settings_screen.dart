import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:google_fonts/google_fonts.dart';

import 'services/current_user_profile.dart';
import 'utils/profile_utils.dart';
import 'widgets/avatar_stack.dart';
import 'widgets/biqoe_ui.dart';

typedef SettingsMap = Map<String, dynamic>;

/// Configuración. Ya NO es un tab: se abre desde la burbuja de perfil
/// (arriba a la derecha) con context.push('/settings').
class SettingsScreen extends StatefulWidget {
  final String userId;
  final List<SettingsMap> savedDestinations;

  const SettingsScreen({
    super.key,
    required this.userId,
    required this.savedDestinations,
  });

  @override
  SettingsScreenState createState() => SettingsScreenState();
}

class SettingsScreenState extends State<SettingsScreen> {
  bool isAdmin = false;
  bool isSupplier = false;
  bool isGuest = false;
  bool isLoading = true;
  final Logger logger = Logger();

  final Color primaryColor = const Color.fromRGBO(17, 48, 73, 1);

  @override
  void initState() {
    super.initState();
    _checkUserRoles();
    CurrentUserProfile.ensureLoaded(widget.userId);
  }

  Future<void> _checkUserRoles() async {
    try {
      final user = FirebaseAuth.instance.currentUser;

      if (user == null || user.isAnonymous) {
        if (mounted) {
          setState(() {
            isGuest = true;
            isLoading = false;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showGuestDialog();
          });
        }
        return;
      }

      final DocumentSnapshot userDoc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(user.uid)
          .get();

      if (userDoc.exists && mounted) {
        final data = userDoc.data() as SettingsMap? ?? {};
        setState(() {
          isAdmin = data['isAdmin'] == true;
          // IMPORTANTE: Si es empleado (tiene associatedSupplierId),
          // asegúrate de poner 'isSupplier': true en su documento de Firestore
          // para que entre en este IF.
          isSupplier = data['isSupplier'] == true;
          isGuest = false;
        });
      }
    } catch (e) {
      logger.e('Error al verificar los roles del usuario: $e');
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  void _showGuestDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: Dialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: _GuestContent(primaryColor: primaryColor),
          ),
        ),
      ),
    );
  }

  void _goBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(
        backgroundColor: Color.fromARGB(255, 243, 248, 255),
        body: Center(),
      );
    }

    if (isGuest) {
      return Scaffold(
        backgroundColor: const Color.fromARGB(255, 243, 248, 255),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: primaryColor),
            onPressed: _goBack,
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('Configuración',
              style: TextStyle(
                  color: Color.fromRGBO(17, 48, 73, 1),
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Poppins')),
          centerTitle: true,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(30.0),
            child: _GuestContent(primaryColor: primaryColor),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: primaryColor),
          onPressed: _goBack,
        ),
        backgroundColor: const Color.fromARGB(255, 243, 248, 255),
        centerTitle: true,
        title: const Text(
          'Configuración',
          style: TextStyle(
              fontSize: 25.0,
              fontWeight: FontWeight.bold,
              fontFamily: 'Poppins',
              color: Color.fromRGBO(17, 48, 73, 1)),
        ),
      ),
      backgroundColor: const Color.fromARGB(255, 243, 248, 255),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              // --- CARD DEL PERFIL PÚBLICO (CENTRADA) ---
              _ProfileCard(userId: widget.userId),

              _tile(
                icon: Icons.person,
                title: 'Cuenta',
                onTap: () => context.push('/account'),
              ),
              // Guardados ahora vive aquí (antes era un tab).
              _tile(
                icon: Icons.favorite_border_rounded,
                title: 'Guardados',
                onTap: () => context.push('/saved'),
              ),
              _tile(
                icon: Icons.description_outlined,
                title: 'Términos y condiciones',
                onTap: () => context.push('/terms'),
              ),
              _tile(
                icon: Icons.support_agent_outlined,
                title: 'Soporte',
                onTap: () => context.push('/support'),
              ),
              if (isAdmin)
                _tile(
                  icon: Icons.group,
                  title: 'Biqoe team',
                  onTap: () => context.push('/admin/team'),
                ),

              // --- ÁREA DE PROVEEDOR (SIMPLIFICADO) ---
              if (isSupplier)
                _tile(
                  icon: Icons.business_center,
                  title: 'Área de proveedor',
                  onTap: () => context.push('/supplier/dashboard'),
                ),

              ListTile(
                leading: const Icon(Icons.logout,
                    color: Color.fromRGBO(240, 169, 52, 1)),
                title: const Text('Cerrar sesión',
                    style: TextStyle(
                        color: Color.fromRGBO(240, 169, 52, 1),
                        fontFamily: 'Poppins')),
                onTap: () async {
                  await FirebaseAuth.instance.signOut();
                  CurrentUserProfile.clear();
                  if (context.mounted) {
                    context.go('/login');
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: const Color.fromRGBO(17, 48, 73, 1)),
      title: Text(title,
          style: const TextStyle(
              fontFamily: 'Poppins', color: Color.fromRGBO(17, 48, 73, 1))),
      trailing: const Icon(Icons.arrow_forward_ios,
          color: Color.fromRGBO(17, 48, 73, 1)),
      onTap: onTap,
    );
  }
}

/// Card superior centrada: foto, edad, nombre y contadores minimalistas.
class _ProfileCard extends StatelessWidget {
  final String userId;
  const _ProfileCard({required this.userId});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SettingsMap?>(
      valueListenable: CurrentUserProfile.data,
      builder: (context, data, _) {
        final name = userFullName(data) ??
            FirebaseAuth.instance.currentUser?.displayName ??
            '';
        final age = calculateAge(toDateTime(data?['birthDate']));
        final rep = userReputation(data);
        final photo = userPhoto(data);

        final int positives = rep['positivas'] ?? 0;
        final int negatives = rep['negativas'] ?? 0;
        final int verified = rep['verificadas'] ?? 0;

        Widget counter(IconData icon, int v, Color c) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: c.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: c, size: 15),
                ),
                const SizedBox(width: 6),
                Text(
                  '$v',
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    color: BiqoeColors.primary,
                    fontSize: 15,
                  ),
                ),
              ],
            );

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: kSoftShadow,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              onTap: () => context.push('/profile/me'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Foto principal centrada + píldora de edad sobresaliendo
                    Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.bottomCenter,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            color: BiqoeColors.softBlue,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: photo.isNotEmpty
                              ? BiqoeAvatarSquare(url: photo)
                              : Center(
                                  child: Text(
                                    initialOf(name),
                                    style: GoogleFonts.poppins(
                                      fontSize: 34,
                                      fontWeight: FontWeight.bold,
                                      color: BiqoeColors.primary,
                                    ),
                                  ),
                                ),
                        ),
                        if (age != null)
                          Positioned(
                            bottom: -10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 3),
                              decoration: BoxDecoration(
                                color: BiqoeColors.primary,
                                borderRadius: BorderRadius.circular(14),
                                border:
                                    Border.all(color: Colors.white, width: 2.5),
                              ),
                              child: Text(
                                '$age años',
                                style: GoogleFonts.poppins(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: age != null ? 18 : 12),

                    // Nombre centrado
                    Text(
                      name.isEmpty ? 'Mi perfil' : publicDisplayName(name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontWeight: FontWeight.bold,
                        fontSize: 19,
                        color: BiqoeColors.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Perfil público',
                      style: GoogleFonts.poppins(
                        fontSize: 12,
                        color: Colors.grey[500],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Contadores minimalistas centrados
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 20,
                      runSpacing: 8,
                      children: [
                        counter(Icons.thumb_up_rounded, positives,
                            BiqoeColors.success),
                        counter(Icons.thumb_down_rounded, negatives,
                            BiqoeColors.danger),
                        counter(Icons.verified_rounded, verified,
                            BiqoeColors.accent),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GuestContent extends StatelessWidget {
  final Color primaryColor;

  const _GuestContent({required this.primaryColor});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: primaryColor.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.lock_person_rounded, size: 40, color: primaryColor),
        ),
        const SizedBox(height: 20),
        Text(
          "Acceso restringido",
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: primaryColor,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          "Para configurar tu perfil y ver detalles de tu cuenta, necesitas estar registrado.",
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(
              fontSize: 14, color: Colors.grey[600], height: 1.5),
        ),
        const SizedBox(height: 25),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () {
              if (Navigator.canPop(context)) {
                Navigator.pop(context);
              }
              context.go('/login');
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryColor,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
            child: Text("Iniciar Sesión / Registrarse",
                style: GoogleFonts.poppins(
                    color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            }
            context.go('/');
          },
          child: Text("Volver al inicio",
              style: GoogleFonts.poppins(
                  color: Colors.grey[600], fontWeight: FontWeight.w500)),
        )
      ],
    );
  }
}

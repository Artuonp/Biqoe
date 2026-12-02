import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/cloudinary_service.dart';
import '../../services/current_user_profile.dart';
import '../../services/profile_guard_middleware.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';
import 'face_verification_screen.dart';

/// Edición del perfil público: 3 fotos, verificación facial, edad y bio.
class EditProfileScreen extends StatefulWidget {
  final String userId;
  const EditProfileScreen({super.key, required this.userId});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final TextEditingController _bio = TextEditingController();
  final List<String> _photos = List.filled(kRequiredPhotos, '');
  List<String> _initialPhotos = const [];

  DateTime? _birthDate;
  String _userName = 'Viajero';
  String _faceStatus = kFaceStatusUnverified;
  int _faceAttempts = 0;

  int? _uploadingIndex;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _bio.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _bio.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(widget.userId)
          .get();
      final d = doc.data();
      final photos = userPhotos(d);
      for (int i = 0; i < kRequiredPhotos && i < photos.length; i++) {
        _photos[i] = photos[i];
      }
      _initialPhotos = List<String>.from(_photos);
      _bio.text = (d?['bio'] ?? '').toString();
      _birthDate = toDateTime(d?['birthDate']);
      _userName = userFullName(d) ?? 'Viajero';
      _faceStatus = userFaceStatus(d);
      _faceAttempts = (d?['faceVerificationAttempts'] as num?)?.toInt() ?? 0;
    } catch (e) {
      debugPrint('load profile error: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  bool get _photosChanged {
    if (_initialPhotos.length != _photos.length) return true;
    for (int i = 0; i < _photos.length; i++) {
      if (_initialPhotos[i] != _photos[i]) return true;
    }
    return false;
  }

  bool get _hasAllPhotos =>
      _photos.where((p) => p.isNotEmpty).length >= kRequiredPhotos;

  bool get _isFaceVerified =>
      !_photosChanged && _faceStatus == kFaceStatusVerified;

  int get _words => countWords(_bio.text);
  int? get _age => calculateAge(_birthDate);
  bool get _bioOk => _words <= kMaxBioWords;
  bool get _ageOk => _birthDate == null || (_age ?? 0) >= kMinAge;
  bool get _canSave => !_saving && _bioOk && _ageOk && _uploadingIndex == null;

  int get _completed {
    int c = 0;
    if (_hasAllPhotos) c++;
    if (_isFaceVerified) c++;
    if (_birthDate != null && _ageOk) c++;
    if (_bio.text.trim().isNotEmpty && _bioOk) c++;
    return c;
  }

  Future<void> _pickPhoto(int index) async {
    setState(() => _uploadingIndex = index);
    final url = await CloudinaryService.pickAndUpload();
    if (!mounted) return;
    setState(() {
      _uploadingIndex = null;
      if (url != null) _photos[index] = url;
    });
  }

  Future<void> _pickBirthDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(now.year - 25, now.month, now.day),
      firstDate: DateTime(now.year - 100),
      lastDate: now,
      helpText: 'Fecha de nacimiento',
    );
    if (picked != null) setState(() => _birthDate = picked);
  }

  Future<void> _persistProfile() async {
    final photos = _photos.where((p) => p.isNotEmpty).toList();
    final bool resetFace = _photosChanged;

    final payload = <String, dynamic>{
      'bio': _bio.text.trim(),
      'fotos': photos,
      if (_birthDate != null) 'birthDate': Timestamp.fromDate(_birthDate!),
      if (resetFace) ...{
        'isFaceVerified': false,
        'faceVerificationStatus': kFaceStatusUnverified,
        'faceVerificationAttempts': 0,
      },
    };

    await FirebaseFirestore.instance
        .collection('usuarios')
        .doc(widget.userId)
        .set(payload, SetOptions(merge: true));

    if (resetFace) {
      _faceStatus = kFaceStatusUnverified;
      _faceAttempts = 0;
    }
    _initialPhotos = List<String>.from(_photos);

    ProfileGuardMiddleware.invalidate(widget.userId);
    await CurrentUserProfile.refresh(widget.userId);
  }

  Future<void> _launchFaceVerification() async {
    if (!_hasAllPhotos) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Sube tus $kRequiredPhotos fotos primero.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await _persistProfile();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudieron guardar las fotos.')),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() => _saving = false);

    final validPhotos = _photos.where((p) => p.isNotEmpty).toList();
    await openFaceVerificationScreen(
      context,
      userId: widget.userId,
      profilePhotos: validPhotos,
      userName: _userName,
      initialAttempts: _faceAttempts,
    );

    // Recargamos estado tras volver de la cámara
    await _load();
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    try {
      await _persistProfile();
      if (!mounted) return;
      setState(() => _saving = false);

      // Si ya subió las 3 fotos pero aún no está verificado ni en revisión,
      // lo llevamos directo a verificar su rostro.
      if (_hasAllPhotos &&
          _faceStatus != kFaceStatusVerified &&
          _faceStatus != kFaceStatusPendingManual) {
        await _launchFaceVerification();
        return;
      }

      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Perfil actualizado ✨')));
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/');
      }
    } catch (e) {
      debugPrint('save profile error: $e');
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('No se pudo guardar. Inténtalo de nuevo.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: BiqoeColors.background,
      appBar: AppBar(
        backgroundColor: BiqoeColors.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: BiqoeColors.primary),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        title: Text('Perfil público',
            style: GoogleFonts.poppins(
                color: BiqoeColors.primary,
                fontWeight: FontWeight.bold,
                fontSize: 19)),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: BiqoeColors.primary))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 4, 22, 40),
                  children: [
                    // Progreso (4 pasos)
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: _completed / 4,
                              minHeight: 8,
                              backgroundColor: Colors.grey.shade200,
                              color: BiqoeColors.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text('$_completed/4',
                            style: GoogleFonts.poppins(
                                fontWeight: FontWeight.bold,
                                color: BiqoeColors.primary)),
                      ],
                    ),
                    const SizedBox(height: 22),

                    _title(
                      'Tus fotos',
                      'Exactamente $kRequiredPhotos. En la principal debe verse claramente tu rostro.',
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        for (int i = 0; i < kRequiredPhotos; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: _photoSlot(i)),
                        ],
                      ],
                    ),

                    // Tarjeta de verificación facial
                    const SizedBox(height: 20),
                    _buildFaceVerificationCard(),

                    const SizedBox(height: 26),
                    _title('Fecha de nacimiento',
                        'Solo mostramos tu edad, nunca tu fecha. Mínimo $kMinAge años.'),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: _pickBirthDate,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: kSoftShadow,
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.cake_outlined,
                                color: BiqoeColors.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _birthDate == null
                                    ? 'Elegir fecha'
                                    : '${formatBirthDate(_birthDate!)}  ·  ${_age ?? '-'} años',
                                style: GoogleFonts.poppins(
                                    fontSize: 14.5,
                                    color: _birthDate == null
                                        ? Colors.grey[400]
                                        : BiqoeColors.text),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!_ageOk)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, left: 4),
                        child: Text('Debes tener al menos $kMinAge años.',
                            style: GoogleFonts.poppins(
                                color: BiqoeColors.danger, fontSize: 12.5)),
                      ),

                    const SizedBox(height: 26),
                    _title('Bio', 'Cuéntale al grupo quién eres.'),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _bio,
                      minLines: 5,
                      maxLines: 10,
                      textCapitalization: TextCapitalization.sentences,
                      style: GoogleFonts.poppins(fontSize: 14.5, height: 1.5),
                      decoration: InputDecoration(
                        hintText:
                            'Me encanta el senderismo, los atardeceres...',
                        hintStyle: GoogleFonts.poppins(
                            color: Colors.grey[400], fontSize: 14),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.all(18),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide.none),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '$_words/$kMaxBioWords palabras',
                        style: GoogleFonts.poppins(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _bioOk ? Colors.grey[500] : BiqoeColors.danger,
                        ),
                      ),
                    ),

                    const SizedBox(height: 26),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: BiqoeColors.primary,
                          disabledBackgroundColor: Colors.grey.shade300,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: _canSave ? _save : null,
                        child: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Text(
                                _hasAllPhotos &&
                                        !_isFaceVerified &&
                                        _faceStatus != kFaceStatusPendingManual
                                    ? 'Guardar y verificar rostro'
                                    : 'Guardar perfil',
                                style: GoogleFonts.poppins(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15.5,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildFaceVerificationCard() {
    final effectiveStatus =
        _photosChanged ? kFaceStatusUnverified : _faceStatus;

    IconData icon;
    Color color;
    String title;
    String subtitle;
    String? actionText;

    if (effectiveStatus == kFaceStatusVerified) {
      icon = Icons.verified_rounded;
      color = BiqoeColors.success;
      title = 'Rostro verificado';
      subtitle = 'Si cambias tus fotos, deberás verificar tu rostro de nuevo.';
      actionText = null;
    } else if (effectiveStatus == kFaceStatusPendingManual) {
      icon = Icons.hourglass_top_rounded;
      color = BiqoeColors.accent;
      title = 'Verificación en revisión';
      subtitle =
          'El equipo de Biqoe está revisando tu foto. Tu perfil se activará al aprobarse.';
      actionText = null;
    } else if (effectiveStatus == kFaceStatusRejected) {
      icon = Icons.error_outline_rounded;
      color = BiqoeColors.danger;
      title = 'Verificación rechazada';
      subtitle =
          'Asegúrate de subir una foto principal clara y vuelve a verificar tu rostro.';
      actionText = 'Reintentar';
    } else {
      icon = Icons.face_retouching_natural_rounded;
      color = BiqoeColors.primary;
      title = 'Verificación facial obligatoria';
      subtitle = _hasAllPhotos
          ? 'Toma una selfie rápida para confirmar que eres la persona de tus fotos.'
          : 'Sube tus $kRequiredPhotos fotos para habilitar la verificación.';
      actionText = _hasAllPhotos ? 'Verificar' : null;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: kSoftShadow,
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    color: BiqoeColors.primary,
                  ),
                ),
                Text(
                  subtitle,
                  style: GoogleFonts.poppins(
                    fontSize: 11.5,
                    color: Colors.grey[600],
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (actionText != null) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _saving ? null : _launchFaceVerification,
              child: Text(
                actionText,
                style: GoogleFonts.poppins(
                  fontWeight: FontWeight.bold,
                  color: BiqoeColors.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _title(String t, String sub) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t,
              style: GoogleFonts.poppins(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: BiqoeColors.primary)),
          Text(sub,
              style:
                  GoogleFonts.poppins(fontSize: 12.5, color: Colors.grey[600])),
        ],
      );

  Widget _photoSlot(int i) {
    final url = _photos[i];
    final uploading = _uploadingIndex == i;
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: GestureDetector(
        onTap: uploading ? null : () => _pickPhoto(i),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            boxShadow: kSoftShadow,
            border: i == 0 && url.isEmpty
                ? Border.all(color: BiqoeColors.accent, width: 1.5)
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url.isNotEmpty)
                CachedNetworkImage(imageUrl: url, fit: BoxFit.cover)
              else
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_a_photo_outlined,
                        color: Colors.grey[400], size: 28),
                    const SizedBox(height: 6),
                    Text(i == 0 ? 'Principal' : 'Foto ${i + 1}',
                        style: GoogleFonts.poppins(
                            fontSize: 11.5, color: Colors.grey[500])),
                  ],
                ),
              if (uploading)
                Container(
                  color: Colors.white70,
                  child: const Center(
                      child: CircularProgressIndicator(
                          color: BiqoeColors.primary)),
                ),
              if (url.isNotEmpty && !uploading)
                Positioned(
                  top: 6,
                  right: 6,
                  child: GestureDetector(
                    onTap: () => setState(() => _photos[i] = ''),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                          color: Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.close_rounded,
                          size: 16, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:math';

import 'package:camera/camera.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/cloudinary_service.dart';
import '../../services/current_user_profile.dart';
import '../../services/face_verification/face_verification_engine.dart';
import '../../services/profile_guard_middleware.dart';
import '../../utils/profile_utils.dart';
import '../../widgets/biqoe_ui.dart';

/// Abre la pantalla de verificación facial. Devuelve `true` si quedó verificado.
Future<bool?> openFaceVerificationScreen(
  BuildContext context, {
  required String userId,
  required List<String> profilePhotos,
  required String userName,
  int initialAttempts = 0,
}) {
  return Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => FaceVerificationScreen(
        userId: userId,
        profilePhotos: profilePhotos,
        userName: userName,
        initialAttempts: initialAttempts,
      ),
    ),
  );
}

class FaceVerificationScreen extends StatefulWidget {
  final String userId;
  final List<String> profilePhotos;
  final String userName;
  final int initialAttempts;

  const FaceVerificationScreen({
    super.key,
    required this.userId,
    required this.profilePhotos,
    required this.userName,
    this.initialAttempts = 0,
  });

  @override
  State<FaceVerificationScreen> createState() => _FaceVerificationScreenState();
}

class _FaceVerificationScreenState extends State<FaceVerificationScreen> {
  final FaceVerificationEngine _engine = createFaceVerificationEngine();
  final ImagePicker _imagePicker = ImagePicker();

  CameraController? _camera;
  int _sensorOrientation = 270;
  late LivenessChallenge _challenge;

  bool _initializing = true;
  bool _processingFrame = false;
  bool _verifying = false;
  bool _faceDetected = false;
  bool _manualSent = false;
  bool _sentViaFallback = false;
  bool _verified = false;

  int _attempts = 0;
  double _lastSimilarity = 0.0;
  DateTime _lastFrameTime = DateTime.fromMillisecondsSinceEpoch(0);

  String _hint = 'Preparando cámara...';
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _attempts = widget.initialAttempts;
    _pickRandomChallenge();
    if (_engine.isSupported) {
      _initCameraAndModel();
    } else {
      _initializing = false;
    }
  }

  void _pickRandomChallenge() {
    const options = LivenessChallenge.values;
    _challenge = options[Random().nextInt(options.length)];
    _hint = _challenge.instruction;
  }

  Future<void> _initCameraAndModel() async {
    setState(() {
      _initializing = true;
      _errorMsg = null;
    });

    // 1. Inicializar el motor de IA por separado para no culpar a la cámara si falla en iOS
    try {
      await _engine.initialize();
    } catch (e) {
      debugPrint('Init TFLite/MLKit model error: $e');
      if (mounted) {
        setState(() {
          _initializing = false;
          _errorMsg =
              'No pudimos iniciar la verificación automática en este dispositivo. Puedes enviar una selfie directa al equipo de Biqoe.';
        });
      }
      return;
    }

    // 2. Inicializar cámara frontal
    try {
      await _camera?.dispose();
      _camera = null;

      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw Exception('No se encontraron cámaras disponibles');
      }

      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _sensorOrientation = front.sensorOrientation;

      final controller = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      _camera = controller;
      setState(() {
        _initializing = false;
        _hint = _challenge.instruction;
      });

      _startStream();
    } catch (e) {
      debugPrint('Init camera error: $e');
      if (mounted) {
        setState(() {
          _initializing = false;
          _errorMsg =
              'No pudimos abrir la cámara frontal. Revisa los permisos o envía una selfie con la cámara de tu teléfono.';
        });
      }
    }
  }

  void _startStream() {
    if (_camera == null || !_camera!.value.isInitialized) return;
    if (_camera!.value.isStreamingImages) return;

    _camera!.startImageStream((CameraImage image) async {
      if (_processingFrame || _verifying || _verified || _manualSent) return;

      // Analizar máximo ~3 frames por segundo para mantener fluidez total
      final now = DateTime.now();
      if (now.difference(_lastFrameTime).inMilliseconds < 320) return;
      _lastFrameTime = now;
      _processingFrame = true;

      try {
        final feedback = await _engine.processLiveFrame(
          cameraImage: image,
          sensorOrientation: _sensorOrientation,
          challenge: _challenge,
        );

        if (!mounted) return;
        setState(() {
          _faceDetected = feedback.faceDetected && !feedback.multipleFaces;
          _hint = feedback.hint;
        });

        if (feedback.challengePassed) {
          await _captureAndVerify();
        }
      } catch (e) {
        debugPrint('Frame error: $e');
      } finally {
        _processingFrame = false;
      }
    });
  }

  Future<void> _captureAndVerify() async {
    if (_verifying || _camera == null) return;
    setState(() {
      _verifying = true;
      _errorMsg = null;
      _hint = 'Comparando con tus fotos de perfil...';
    });

    try {
      if (_camera!.value.isStreamingImages) {
        await _camera!.stopImageStream();
      }

      final XFile shot = await _camera!.takePicture();
      final Uint8List selfieBytes = await shot.readAsBytes();

      final result = await _engine.compareSelfieWithProfilePhotos(
        selfieBytes: selfieBytes,
        selfieFilePath: shot.path,
        profilePhotoUrls: widget.profilePhotos,
        threshold: kFaceSimilarityThreshold,
      );

      _lastSimilarity = result.similarity;

      if (result.matched) {
        await _markVerified();
        return;
      }

      // Falló el intento
      final nextAttempts = _attempts + 1;
      await FirebaseFirestore.instance
          .collection('usuarios')
          .doc(widget.userId)
          .set({
        'faceVerificationAttempts': nextAttempts,
        'isFaceVerified': false,
      }, SetOptions(merge: true));

      if (!mounted) return;
      setState(() => _attempts = nextAttempts);

      // AL 3ER INTENTO FALLIDO -> Envío automático al equipo de Biqoe
      if (nextAttempts >= kMaxFaceVerificationAttempts) {
        await _sendToManualReview(selfieBytes);
        return;
      }

      setState(() {
        _verifying = false;
        _errorMsg = result.errorMessage ??
            'No pudimos confirmar tu rostro. Intento $_attempts de $kMaxFaceVerificationAttempts.';
      });
    } catch (e) {
      debugPrint('Verify error: $e');
      if (mounted) {
        setState(() {
          _verifying = false;
          _errorMsg = 'Hubo un problema al capturar tu foto. Intenta de nuevo.';
        });
      }
    }
  }

  Future<void> _markVerified() async {
    await FirebaseFirestore.instance
        .collection('usuarios')
        .doc(widget.userId)
        .set({
      'isFaceVerified': true,
      'faceVerificationStatus': kFaceStatusVerified,
      'faceVerificationAttempts': 0,
      'faceVerificationUpdatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    ProfileGuardMiddleware.invalidate(widget.userId);
    await CurrentUserProfile.refresh(widget.userId);

    if (!mounted) return;
    setState(() {
      _verifying = false;
      _verified = true;
    });

    await Future.delayed(const Duration(milliseconds: 1100));
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _sendToManualReview(
    Uint8List selfieBytes, {
    String source = 'auto_attempts_exceeded',
  }) async {
    setState(() {
      _verifying = true;
      _hint = 'Enviando foto al equipo de Biqoe para revisión...';
      _errorMsg = null;
    });

    try {
      final selfieUrl = await CloudinaryService.uploadBytes(
        selfieBytes,
        'selfie_${widget.userId}.jpg',
      );
      if (selfieUrl == null || selfieUrl.isEmpty) {
        throw Exception('Cloudinary no devolvió URL');
      }

      final batch = FirebaseFirestore.instance.batch();

      final reqRef = FirebaseFirestore.instance
          .collection('face_verifications')
          .doc(widget.userId);

      batch.set(reqRef, {
        'userId': widget.userId,
        'userName': widget.userName,
        'profilePhotos': widget.profilePhotos,
        'selfieUrl': selfieUrl,
        'status': 'pending',
        'source': source,
        'lastSimilarity': _lastSimilarity,
        'attempts': _attempts,
        'createdAt': FieldValue.serverTimestamp(),
      });

      final userRef =
          FirebaseFirestore.instance.collection('usuarios').doc(widget.userId);

      batch.set(
        userRef,
        {
          'isFaceVerified': false,
          'faceVerificationStatus': kFaceStatusPendingManual,
          'faceVerificationAttempts': _attempts,
          'faceVerificationUpdatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );

      await batch.commit();
      ProfileGuardMiddleware.invalidate(widget.userId);
      await CurrentUserProfile.refresh(widget.userId);

      if (!mounted) return;
      setState(() {
        _verifying = false;
        _manualSent = true;
      });
    } catch (e) {
      debugPrint('Manual review upload error: $e');
      if (mounted) {
        setState(() {
          _verifying = false;
          _errorMsg =
              'No pudimos enviar tu foto a revisión. Revisa tu conexión e intenta otra vez.';
        });
      }
    }
  }

  /// Bypass para iOS/Android: abre la cámara nativa del teléfono y envía directo a Biqoe Team
  Future<void> _manualCameraFallback() async {
    if (_verifying) return;
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 85,
        maxWidth: 1080,
      );
      if (picked == null || !mounted) return;

      final Uint8List selfieBytes = await picked.readAsBytes();
      _sentViaFallback = true;
      await _sendToManualReview(
        selfieBytes,
        source: defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios_manual_fallback'
            : 'android_manual_fallback',
      );
    } catch (e) {
      debugPrint('Manual camera fallback error: $e');
      if (mounted) {
        setState(() {
          _verifying = false;
          _errorMsg =
              'No pudimos abrir la cámara del teléfono. Verifica los permisos en Ajustes > Biqoe.';
        });
      }
    }
  }

  Future<void> _retry() async {
    if (_camera == null || !_camera!.value.isInitialized) {
      _pickRandomChallenge();
      await _initCameraAndModel();
      return;
    }

    setState(() {
      _errorMsg = null;
      _faceDetected = false;
    });
    _pickRandomChallenge();
    try {
      await _engine.initialize();
      _startStream();
    } catch (e) {
      debugPrint('Retry error: $e');
      if (mounted) {
        setState(() {
          _errorMsg =
              'No pudimos reiniciar la verificación automática. Puedes enviar una selfie directa al equipo de Biqoe.';
        });
      }
    }
  }

  /// Opción para Web (donde TFLite nativo no corre)
  Future<void> _webManualFallback() async {
    setState(() => _verifying = true);
    final url = await CloudinaryService.pickAndUpload();
    if (!mounted) return;
    if (url == null || url.isEmpty) {
      setState(() => _verifying = false);
      return;
    }

    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.set(
        FirebaseFirestore.instance
            .collection('face_verifications')
            .doc(widget.userId),
        {
          'userId': widget.userId,
          'userName': widget.userName,
          'profilePhotos': widget.profilePhotos,
          'selfieUrl': url,
          'status': 'pending',
          'source': 'web_manual_fallback',
          'lastSimilarity': 0.0,
          'attempts': kMaxFaceVerificationAttempts,
          'createdAt': FieldValue.serverTimestamp(),
        },
      );
      batch.set(
        FirebaseFirestore.instance.collection('usuarios').doc(widget.userId),
        {
          'isFaceVerified': false,
          'faceVerificationStatus': kFaceStatusPendingManual,
          'faceVerificationUpdatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      await batch.commit();
      ProfileGuardMiddleware.invalidate(widget.userId);
      await CurrentUserProfile.refresh(widget.userId);

      if (mounted) {
        setState(() {
          _verifying = false;
          _sentViaFallback = true;
          _manualSent = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _verifying = false;
          _errorMsg = 'No pudimos enviar la foto. Intenta de nuevo.';
        });
      }
    }
  }

  @override
  void dispose() {
    _camera?.dispose();
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: BiqoeColors.background,
      appBar: AppBar(
        backgroundColor: BiqoeColors.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: BiqoeColors.primary),
          onPressed: () => Navigator.pop(context, _verified),
        ),
        title: Text(
          'Verificar rostro',
          style: GoogleFonts.poppins(
            color: BiqoeColors.primary,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _buildContent(),
          ),
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_verified) {
      return _statusView(
        icon: Icons.verified_rounded,
        color: BiqoeColors.success,
        title: '¡Rostro verificado!',
        subtitle:
            'Tu identidad coincide con tus fotos. Ya puedes unirte y crear planes.',
      );
    }

    if (_manualSent) {
      return _statusView(
        icon: Icons.hourglass_top_rounded,
        color: BiqoeColors.accent,
        title: 'Enviado a revisión',
        subtitle: _sentViaFallback
            ? 'Enviamos tu selfie al equipo de Biqoe para verificar tu identidad manualmente. Revisaremos tu perfil pronto.'
            : 'Tras $kMaxFaceVerificationAttempts intentos enviamos tu foto al equipo de Biqoe. Revisaremos que seas tú pronto; mientras tanto tu perfil seguirá pendiente.',
        buttonLabel: 'Entendido',
        onPressed: () => Navigator.pop(context, false),
      );
    }

    if (!_engine.isSupported) {
      return _statusView(
        icon: Icons.phone_iphone_rounded,
        color: BiqoeColors.primary,
        title: 'Verificación desde el móvil',
        subtitle:
            'La verificación automática en tiempo real funciona en la app de Android e iOS. También puedes subir una selfie ahora para que el equipo de Biqoe la revise manualmente.',
        buttonLabel: _verifying ? 'Enviando...' : 'Subir selfie para revisión',
        onPressed: _verifying ? null : _webManualFallback,
      );
    }

    if (_initializing) {
      return const Center(
        child: CircularProgressIndicator(color: BiqoeColors.primary),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        children: [
          Text(
            'Comprobamos que eres la persona de tus fotos. La selfie no se publicará en tu perfil.',
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(
              fontSize: 12.5,
              color: Colors.grey[600],
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              'Intento ${(_attempts + 1).clamp(1, kMaxFaceVerificationAttempts)} de $kMaxFaceVerificationAttempts',
              style: GoogleFonts.poppins(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: BiqoeColors.primary,
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Marco ovalado de la cámara
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(180),
                    border: Border.all(
                      color: _verifying
                          ? BiqoeColors.accent
                          : _faceDetected
                              ? BiqoeColors.success
                              : Colors.grey.shade300,
                      width: 4,
                    ),
                    boxShadow: kSoftShadow,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_camera != null && _camera!.value.isInitialized)
                        FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: _camera!.value.previewSize?.height ?? 300,
                            height: _camera!.value.previewSize?.width ?? 400,
                            child: CameraPreview(_camera!),
                          ),
                        ),
                      if (_verifying)
                        Container(
                          color: Colors.black45,
                          child: const Center(
                            child: CircularProgressIndicator(
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Instrucción o error
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _errorMsg != null
                  ? BiqoeColors.danger.withValues(alpha: 0.08)
                  : Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: _errorMsg != null ? null : kSoftShadow,
            ),
            child: Text(
              _errorMsg ?? _hint,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _errorMsg != null
                    ? BiqoeColors.danger
                    : BiqoeColors.primary,
              ),
            ),
          ),

          if (_errorMsg != null && !_verifying) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: BiqoeColors.primary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: _manualCameraFallback,
                child: Text(
                  'Enviar selfie a Biqoe Team',
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: BiqoeColors.primary),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: _retry,
                child: Text(
                  'Intentar de nuevo',
                  style: GoogleFonts.poppins(
                    color: BiqoeColors.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusView({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    String? buttonLabel,
    VoidCallback? onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 82,
            height: 82,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 42, color: color),
          ),
          const SizedBox(height: 22),
          Text(
            title,
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(
              fontSize: 21,
              fontWeight: FontWeight.bold,
              color: BiqoeColors.primary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(
              fontSize: 13.5,
              color: Colors.grey[600],
              height: 1.55,
            ),
          ),
          if (buttonLabel != null) ...[
            const SizedBox(height: 26),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: BiqoeColors.primary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: onPressed,
                child: Text(
                  buttonLabel,
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

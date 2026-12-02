import 'dart:typed_data';

enum LivenessChallenge {
  blink,
  smile,
}

extension LivenessChallengeText on LivenessChallenge {
  String get instruction {
    switch (this) {
      case LivenessChallenge.blink:
        return 'Mira al frente y parpadea';
      case LivenessChallenge.smile:
        return 'Mira a la cámara y sonríe';
    }
  }
}

class FaceCompareResult {
  final bool supported;
  final bool matched;
  final double similarity;
  final String? errorMessage;

  const FaceCompareResult({
    required this.supported,
    required this.matched,
    required this.similarity,
    this.errorMessage,
  });
}

class LiveFrameFeedback {
  final bool faceDetected;
  final bool multipleFaces;
  final bool challengePassed;
  final String hint;

  const LiveFrameFeedback({
    required this.faceDetected,
    required this.multipleFaces,
    required this.challengePassed,
    required this.hint,
  });
}

abstract class FaceVerificationEngine {
  bool get isSupported;

  Future<void> initialize();

  /// Analiza un frame de la cámara en vivo (recibe `CameraImage` en móvil).
  Future<LiveFrameFeedback> processLiveFrame({
    required Object cameraImage,
    required int sensorOrientation,
    required LivenessChallenge challenge,
  });

  /// Compara la selfie capturada contra todas las fotos del perfil.
  Future<FaceCompareResult> compareSelfieWithProfilePhotos({
    required Uint8List selfieBytes,
    required String selfieFilePath,
    required List<String> profilePhotoUrls,
    required double threshold,
  });

  Future<void> dispose();
}

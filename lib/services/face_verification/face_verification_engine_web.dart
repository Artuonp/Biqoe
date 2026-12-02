import 'dart:typed_data';
import 'face_verification_types.dart';

FaceVerificationEngine createPlatformFaceEngine() =>
    _WebFaceVerificationEngine();

class _WebFaceVerificationEngine implements FaceVerificationEngine {
  @override
  bool get isSupported => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<LiveFrameFeedback> processLiveFrame({
    required Object cameraImage,
    required int sensorOrientation,
    required LivenessChallenge challenge,
  }) async {
    return const LiveFrameFeedback(
      faceDetected: false,
      multipleFaces: false,
      challengePassed: false,
      hint: 'Disponible en la app móvil',
    );
  }

  @override
  Future<FaceCompareResult> compareSelfieWithProfilePhotos({
    required Uint8List selfieBytes,
    required String selfieFilePath,
    required List<String> profilePhotoUrls,
    required double threshold,
  }) async {
    return const FaceCompareResult(
      supported: false,
      matched: false,
      similarity: 0,
      errorMessage: 'La verificación automática funciona en Android e iOS.',
    );
  }

  @override
  Future<void> dispose() async {}
}

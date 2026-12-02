import 'face_verification_types.dart';
import 'face_verification_engine_web.dart'
    if (dart.library.io) 'face_verification_engine_mobile.dart';

export 'face_verification_types.dart';

FaceVerificationEngine createFaceVerificationEngine() =>
    createPlatformFaceEngine();

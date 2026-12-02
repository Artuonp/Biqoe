import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import 'face_verification_types.dart';

typedef FaceEmbedding = List<double>;

FaceVerificationEngine createPlatformFaceEngine() =>
    _MobileFaceVerificationEngine();

class _CropRequest {
  final Uint8List imageBytes;
  final int left;
  final int top;
  final int width;
  final int height;
  final int targetW;
  final int targetH;

  const _CropRequest({
    required this.imageBytes,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.targetW,
    required this.targetH,
  });
}

/// Corre en un Isolate aparte para no congelar la UI.
Float32List? _preprocessFaceIsolate(_CropRequest req) {
  final decoded = img.decodeImage(req.imageBytes);
  if (decoded == null) return null;

  // Corrige la rotación EXIF de fotos de cámara frontal
  final oriented = img.bakeOrientation(decoded);

  final x = req.left.clamp(0, oriented.width - 1);
  final y = req.top.clamp(0, oriented.height - 1);
  final right = (req.left + req.width).clamp(x + 1, oriented.width);
  final bottom = (req.top + req.height).clamp(y + 1, oriented.height);
  final w = right - x;
  final h = bottom - y;

  final cropped = img.copyCrop(oriented, x: x, y: y, width: w, height: h);
  final resized =
      img.copyResize(cropped, width: req.targetW, height: req.targetH);

  final buffer = Float32List(req.targetW * req.targetH * 3);
  int idx = 0;
  for (int py = 0; py < req.targetH; py++) {
    for (int px = 0; px < req.targetW; px++) {
      final p = resized.getPixel(px, py);
      buffer[idx++] = (p.r.toDouble() - 127.5) / 128.0;
      buffer[idx++] = (p.g.toDouble() - 127.5) / 128.0;
      buffer[idx++] = (p.b.toDouble() - 127.5) / 128.0;
    }
  }
  return buffer;
}

class _MobileFaceVerificationEngine implements FaceVerificationEngine {
  static const String _modelAsset = 'assets/models/mobilefacenet.tflite';

  FaceDetector? _liveDetector;
  FaceDetector? _staticDetector;
  Interpreter? _interpreter;

  int _inputH = 112;
  int _inputW = 112;
  int _embeddingSize = 192;
  bool _sawEyesClosed = false;

  @override
  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  @override
  Future<void> initialize() async {
    _sawEyesClosed = false;

    _liveDetector ??= FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        performanceMode: FaceDetectorMode.fast,
        minFaceSize: 0.2,
      ),
    );

    // minFaceSize bajo (0.05) para detectar rostros en fotos tomadas desde lejos
    _staticDetector ??= FaceDetector(
      options: FaceDetectorOptions(
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.05,
      ),
    );

    if (_interpreter == null) {
      final interpreter = await Interpreter.fromAsset(_modelAsset);
      final inShape = interpreter.getInputTensor(0).shape;
      final outShape = interpreter.getOutputTensor(0).shape;
      if (inShape.length == 4) {
        _inputH = inShape[1];
        _inputW = inShape[2];
      }
      if (outShape.isNotEmpty) {
        _embeddingSize = outShape.last;
      }
      _interpreter = interpreter;
    }
  }

  @override
  Future<LiveFrameFeedback> processLiveFrame({
    required Object cameraImage,
    required int sensorOrientation,
    required LivenessChallenge challenge,
  }) async {
    if (_liveDetector == null || cameraImage is! CameraImage) {
      return const LiveFrameFeedback(
        faceDetected: false,
        multipleFaces: false,
        challengePassed: false,
        hint: 'Preparando cámara...',
      );
    }

    final inputImage = _toInputImage(cameraImage, sensorOrientation);
    if (inputImage == null) {
      return const LiveFrameFeedback(
        faceDetected: false,
        multipleFaces: false,
        challengePassed: false,
        hint: 'Centra tu rostro en el óvalo',
      );
    }

    final faces = await _liveDetector!.processImage(inputImage);
    if (faces.isEmpty) {
      return const LiveFrameFeedback(
        faceDetected: false,
        multipleFaces: false,
        challengePassed: false,
        hint: 'Coloca tu rostro dentro del marco',
      );
    }
    if (faces.length > 1) {
      return const LiveFrameFeedback(
        faceDetected: true,
        multipleFaces: true,
        challengePassed: false,
        hint: 'Solo debes aparecer tú en la cámara',
      );
    }

    final face = faces.first;
    bool passed = false;

    switch (challenge) {
      case LivenessChallenge.blink:
        final left = face.leftEyeOpenProbability;
        final right = face.rightEyeOpenProbability;
        if (left != null && right != null) {
          if (left < 0.42 && right < 0.42) {
            _sawEyesClosed = true;
          } else if (_sawEyesClosed && left > 0.65 && right > 0.65) {
            passed = true;
          }
        }
        break;
      case LivenessChallenge.smile:
        final smile = face.smilingProbability;
        if (smile != null && smile > 0.65) {
          passed = true;
        }
        break;
    }

    return LiveFrameFeedback(
      faceDetected: true,
      multipleFaces: false,
      challengePassed: passed,
      hint: passed ? '¡Perfecto! Capturando...' : challenge.instruction,
    );
  }

  @override
  Future<FaceCompareResult> compareSelfieWithProfilePhotos({
    required Uint8List selfieBytes,
    required String selfieFilePath,
    required List<String> profilePhotoUrls,
    required double threshold,
  }) async {
    await initialize();

    final tempDir = await Directory.systemTemp.createTemp('biqoe_face_');
    try {
      // 1. Detectar rostro y extraer vector de la selfie una sola vez
      final selfieFaces = await _staticDetector!
          .processImage(InputImage.fromFilePath(selfieFilePath));
      if (selfieFaces.length != 1) {
        return FaceCompareResult(
          supported: true,
          matched: false,
          similarity: 0,
          errorMessage: selfieFaces.isEmpty
              ? 'No detectamos tu rostro con claridad. Busca buena luz.'
              : 'Asegúrate de aparecer solo tú en la selfie.',
        );
      }

      final selfieVec =
          await _extractEmbedding(selfieBytes, selfieFaces.first.boundingBox);
      if (selfieVec == null) {
        return const FaceCompareResult(
          supported: true,
          matched: false,
          similarity: 0,
          errorMessage: 'No se pudo procesar tu selfie. Intenta nuevamente.',
        );
      }

      // 2. Comparar contra todas las fotos del perfil; aprueba si cualquiera coincide
      double bestSimilarity = 0.0;
      bool detectedAnyProfileFace = false;

      for (int i = 0; i < profilePhotoUrls.length; i++) {
        final url = profilePhotoUrls[i].trim();
        if (url.isEmpty) continue;

        final res = await http.get(Uri.parse(url));
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) continue;

        final profileBytes = res.bodyBytes;
        final profileFile = File('${tempDir.path}/profile_$i.jpg');
        await profileFile.writeAsBytes(profileBytes, flush: true);

        final profileFaces = await _staticDetector!
            .processImage(InputImage.fromFilePath(profileFile.path));
        if (profileFaces.isEmpty) continue;

        detectedAnyProfileFace = true;

        // Si hay varios rostros en la foto, tomamos el principal (más grande)
        profileFaces.sort((a, b) {
          final areaA = a.boundingBox.width * a.boundingBox.height;
          final areaB = b.boundingBox.width * b.boundingBox.height;
          return areaB.compareTo(areaA);
        });

        final profileVec = await _extractEmbedding(
            profileBytes, profileFaces.first.boundingBox);
        if (profileVec == null) continue;

        final sim = _cosineSimilarity(selfieVec, profileVec);
        if (sim > bestSimilarity) bestSimilarity = sim;

        if (sim >= threshold) {
          return FaceCompareResult(
            supported: true,
            matched: true,
            similarity: sim,
          );
        }
      }

      if (!detectedAnyProfileFace) {
        return const FaceCompareResult(
          supported: true,
          matched: false,
          similarity: 0,
          errorMessage:
              'No detectamos tu rostro con claridad en tus fotos de perfil. Sube al menos una donde se vea bien tu cara.',
        );
      }

      return FaceCompareResult(
        supported: true,
        matched: false,
        similarity: bestSimilarity,
        errorMessage:
            'No pudimos confirmar la coincidencia. Intenta con mejor luz y sin lentes oscuros.',
      );
    } catch (e) {
      debugPrint('FaceCompare error: $e');
      return const FaceCompareResult(
        supported: true,
        matched: false,
        similarity: 0,
        errorMessage:
            'Ocurrió un error analizando tu rostro. Intenta de nuevo.',
      );
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }

  Future<FaceEmbedding?> _extractEmbedding(Uint8List bytes, Rect box) async {
    // 12% de margen alrededor del rostro para mejorar precisión con lentes
    final padX = (box.width * 0.12).round();
    final padY = (box.height * 0.12).round();

    final flat = await compute(
      _preprocessFaceIsolate,
      _CropRequest(
        imageBytes: bytes,
        left: box.left.round() - padX,
        top: box.top.round() - padY,
        width: box.width.round() + (padX * 2),
        height: box.height.round() + (padY * 2),
        targetW: _inputW,
        targetH: _inputH,
      ),
    );
    if (flat == null || _interpreter == null) return null;

    int idx = 0;
    final input4D = List.generate(
      1,
      (_) => List.generate(
        _inputH,
        (_) => List.generate(
          _inputW,
          (_) => [flat[idx++], flat[idx++], flat[idx++]],
        ),
      ),
    );

    final output = List.generate(1, (_) => List.filled(_embeddingSize, 0.0));
    _interpreter!.run(input4D, output);

    return _l2Normalize(output[0]);
  }

  FaceEmbedding _l2Normalize(FaceEmbedding vec) {
    double sum = 0;
    for (final v in vec) {
      sum += v * v;
    }
    final norm = math.sqrt(sum);
    if (norm == 0) return vec;
    return vec.map((v) => v / norm).toList();
  }

  double _cosineSimilarity(FaceEmbedding a, FaceEmbedding b) {
    double dot = 0;
    final len = math.min(a.length, b.length);
    for (int i = 0; i < len; i++) {
      dot += a[i] * b[i];
    }
    return dot.clamp(-1.0, 1.0);
  }

  InputImage? _toInputImage(CameraImage image, int sensorOrientation) {
    final rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;

    if (image.planes.isEmpty) return null;

    final bytesBuilder = WriteBuffer();
    for (final plane in image.planes) {
      bytesBuilder.putUint8List(plane.bytes);
    }
    final bytes = bytesBuilder.done().buffer.asUint8List();

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await _liveDetector?.close();
    await _staticDetector?.close();
    _interpreter?.close();
    _liveDetector = null;
    _staticDetector = null;
    _interpreter = null;
  }
}

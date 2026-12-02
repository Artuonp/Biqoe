import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

/// ⚠️ IMPORTANTE: no me pasaste tu lógica de Cloudinary, así que esta es una
/// implementación estándar (subida "unsigned" con upload preset) que funciona
/// en móvil y web. Tienes dos opciones:
///   1) Rellenar [cloudName] y [uploadPreset] con los de tu cuenta.
///   2) Si ya tienes una función que sube imágenes, reemplaza SOLO el cuerpo
///      de [uploadBytes] para que llame a la tuya y devuelva la URL.
/// Dependencias: image_picker y http.
class CloudinaryService {
  CloudinaryService._();

  static const String cloudName = 'dovz4vf2e';
  static const String uploadPreset = 'ml_default';

  static final ImagePicker _picker = ImagePicker();

  /// Abre la galería, sube la imagen y devuelve la URL segura (o null).
  static Future<String?> pickAndUpload({
    ImageSource source = ImageSource.gallery,
  }) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return null;
      final bytes = await file.readAsBytes();
      return uploadBytes(bytes, file.name);
    } catch (e) {
      debugPrint('Error seleccionando imagen: $e');
      return null;
    }
  }

  static Future<String?> uploadBytes(Uint8List bytes, String filename) async {
    try {
      final uri =
          Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/image/upload');
      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = uploadPreset
        ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: filename));
      final response = await request.send();
      final body = await response.stream.bytesToString();
      if (response.statusCode == 200 || response.statusCode == 201) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return json['secure_url']?.toString();
      }
      debugPrint('Cloudinary error ${response.statusCode}: $body');
      return null;
    } catch (e) {
      debugPrint('Cloudinary excepción: $e');
      return null;
    }
  }
}

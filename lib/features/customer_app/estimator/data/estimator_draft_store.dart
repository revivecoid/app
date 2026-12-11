import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/utils/image_compressor.dart';

/// Survives the login round trip at the end of the estimator wizard.
///
/// The estimator keeps its work in `_EstimatorScreenState`, and login finishes
/// with `context.go('/estimator')` (or a full page reload after the Google
/// OAuth redirect). Either way the widget is rebuilt from scratch, so the
/// photos, the selected panels and the price the user just waited for were
/// lost. This store is the only thing that crosses that boundary.
///
/// It is deliberately not user-scoped: the whole point is that the draft
/// written while the visitor was a guest is read back after they become an
/// identified user. It is cleared when the booking succeeds, and expires so an
/// abandoned draft does not outlive its usefulness.
class EstimatorDraftStore {
  EstimatorDraftStore._();

  static const Duration _maxAge = Duration(hours: 24);

  /// Photos are kept as compressed JPEG (the same pipeline the upload uses),
  /// base64-encoded. 5 photos at the compressor's ceiling is roughly 2 MB of
  /// text. The cap exists so a huge payload cannot silently fail the whole
  /// write: fields always go in, photos only while they fit.
  static const int _maxPhotoChars = 3 * 1024 * 1024;

  /// The fields half of the draft, written and read separately from the photo
  /// bytes. Photos are big and are re-encoded on every save, so a failure (or a
  /// quota overflow) in that half must never take the cheap, essential half
  /// with it.
  static const String _fieldsKey = 'estimator_draft_v1_fields';
  static const String _photosKey = 'estimator_draft_v1_photos';
  static const String _savedAtKey = 'savedAt';

  static Future<Map<String, dynamic>?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_fieldsKey);
      if (raw == null) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final savedAt = DateTime.tryParse(data[_savedAtKey] as String? ?? '');
      if (savedAt == null || DateTime.now().difference(savedAt) > _maxAge) {
        await clear();
        return null;
      }
      // Photos ride along under their own key so callers see one draft map.
      final photos = prefs.getString(_photosKey);
      if (photos != null) {
        try {
          data['photos'] = jsonDecode(photos);
        } catch (_) {
          // A corrupt photo blob only costs the images, never the fields.
        }
      }
      return data;
    } catch (e) {
      debugPrint('[EstimatorDraft] load failed: $e');
      return null;
    }
  }

  /// Writes [fields] over the existing draft, keeping everything else. Null
  /// values are written as null (they mean "this no longer applies").
  static Future<bool> merge(Map<String, dynamic> fields) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = _decode(prefs.getString(_fieldsKey))..addAll(fields);
      current.remove('photos'); // photos live under _photosKey, not here
      current[_savedAtKey] = DateTime.now().toIso8601String();
      return await prefs.setString(_fieldsKey, jsonEncode(current));
    } catch (e) {
      debugPrint('[EstimatorDraft] save failed: $e');
      return false;
    }
  }

  /// Compresses and stores the currently selected photos. Called only at the
  /// moments where losing them would lose paid-for work (after an estimate,
  /// right before sending the user to login), not on every keystroke.
  ///
  /// Over the cap it stores nothing rather than a truncated set: half the
  /// photos would be worse than none (the estimate was computed from all of
  /// them). The fields half is untouched either way.
  static Future<void> savePhotos(List<XFile> images) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (images.isEmpty) {
        await prefs.remove(_photosKey);
        return;
      }
      final encoded = <String>[];
      var totalChars = 0;
      for (final image in images) {
        final bytes = await ImageCompressor.compressImage(image);
        final text = base64Encode(bytes);
        totalChars += text.length;
        if (totalChars > _maxPhotoChars) {
          debugPrint('[EstimatorDraft] photo payload over cap, keeping fields only');
          return;
        }
        encoded.add(text);
      }
      final ok = await prefs.setString(_photosKey, jsonEncode(encoded));
      if (!ok) debugPrint('[EstimatorDraft] photo draft not persisted (quota?)');
    } catch (e) {
      // A draft is a convenience; it must never break the estimator itself.
      debugPrint('[EstimatorDraft] photo save failed: $e');
    }
  }

  static List<XFile> photosFrom(Map<String, dynamic> draft) {
    final raw = draft['photos'];
    if (raw is! List) return const [];
    final photos = <XFile>[];
    for (var i = 0; i < raw.length; i++) {
      try {
        photos.add(XFile.fromData(
          base64Decode(raw[i] as String),
          name: 'estimator_draft_$i.jpg',
          mimeType: 'image/jpeg',
        ));
      } catch (e) {
        debugPrint('[EstimatorDraft] bad photo $i: $e');
      }
    }
    return photos;
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_fieldsKey);
      await prefs.remove(_photosKey);
    } catch (e) {
      debugPrint('[EstimatorDraft] clear failed: $e');
    }
  }

  static Map<String, dynamic> _decode(String? raw) {
    if (raw == null) return <String, dynamic>{};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}

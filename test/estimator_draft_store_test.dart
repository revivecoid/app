import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:re_v/features/customer_app/estimator/data/estimator_draft_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const fieldsKey = 'estimator_draft_v1_fields';
  const photosKey = 'estimator_draft_v1_photos';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('merge keeps earlier fields and stamps savedAt', () async {
    await EstimatorDraftStore.merge({'step': 1, 'panels': ['hood']});
    await EstimatorDraftStore.merge({'step': 3, 'structuredData': {'total': 10}});

    final draft = await EstimatorDraftStore.load();
    expect(draft, isNotNull);
    expect(draft!['step'], 3);
    expect(draft['panels'], ['hood']);
    expect(draft['structuredData'], {'total': 10});
    expect(draft['savedAt'], isNotNull);
  });

  test('a draft older than the max age is dropped, not restored', () async {
    final stale = jsonEncode({
      'step': 3,
      'savedAt': DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
    });
    SharedPreferences.setMockInitialValues({fieldsKey: stale});

    expect(await EstimatorDraftStore.load(), isNull);
    // …and it is removed, so it cannot resurface later.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(fieldsKey), isNull);
  });

  test('photos round-trip through their own key', () async {
    // The photo half stores base64 JPEG strings under its own key; savePhotos
    // itself needs the native compressor, which flutter test cannot run, so the
    // stored shape is exercised directly here.
    final prefs = await SharedPreferences.getInstance();
    await EstimatorDraftStore.merge({'step': 1});
    await prefs.setString(photosKey, jsonEncode([base64Encode([1, 2, 3, 4])]));

    final draft = await EstimatorDraftStore.load();
    final photos = EstimatorDraftStore.photosFrom(draft!);
    expect(photos, hasLength(1));
    expect(await photos.first.readAsBytes(), [1, 2, 3, 4]);
  });

  test('merge never swallows the photos half into the fields', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(photosKey, jsonEncode([base64Encode([7])]));
    await EstimatorDraftStore.merge({'step': 2, 'photos': ['stale']});

    final stored = prefs.getString(fieldsKey)!;
    expect(stored.contains('stale'), isFalse);
    final draft = await EstimatorDraftStore.load();
    expect(EstimatorDraftStore.photosFrom(draft!), hasLength(1));
  });

  test('a corrupt photo blob never costs the fields', () async {
    SharedPreferences.setMockInitialValues({
      fieldsKey: jsonEncode({'step': 2, 'savedAt': DateTime.now().toIso8601String()}),
      photosKey: '@@ not json @@',
    });

    final draft = await EstimatorDraftStore.load();
    expect(draft!['step'], 2);
    expect(EstimatorDraftStore.photosFrom(draft), isEmpty);
  });

  test('corrupt fields never throw', () async {
    SharedPreferences.setMockInitialValues({fieldsKey: 'not json'});
    expect(await EstimatorDraftStore.load(), isNull);
  });

  test('clear removes both halves', () async {
    final prefs = await SharedPreferences.getInstance();
    await EstimatorDraftStore.merge({'step': 2});
    await prefs.setString(photosKey, jsonEncode([base64Encode([9, 9])]));
    await EstimatorDraftStore.clear();

    expect(await EstimatorDraftStore.load(), isNull);
    expect(prefs.getString(fieldsKey), isNull);
    expect(prefs.getString(photosKey), isNull);
  });
}

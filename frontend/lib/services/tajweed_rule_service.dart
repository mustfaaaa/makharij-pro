import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../data/tajweed_rules.dart';
import '../models/tajweed_rule.dart';

abstract class TajweedRuleService {
  /// Every rule. The rules are in the app, so they are given even when the
  /// bookmarks cannot be read; they are then shown as not saved.
  Future<List<TajweedRule>> getRules();

  /// The rules the reader has bookmarked. Throws when they cannot be read.
  Future<List<TajweedRule>> getSavedRules();
  Future<TajweedRule> getRuleById(String id);
  Future<void> setBookmark(String id, bool saved);

  /// Keeps that the reader has opened a rule's page, which the "rules read"
  /// badge counts.
  Future<void> markRead(String id);
}

/// Rule content is real, static reference material bundled locally (see
/// data/tajweed_rules.dart). Bookmarks are real per-user state, persisted to
/// the same Firestore user document used for targetSurahs.
class LocalTajweedRuleService implements TajweedRuleService {
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  DocumentReference<Map<String, dynamic>> get _doc {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('No signed-in user.');
    return _firestore.collection('users').doc(uid);
  }

  Future<List<String>> _bookmarkedIds() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return const [];
    final snapshot = await _doc.get();
    return (snapshot.data()?['bookmarkedRuleIds'] as List?)?.cast<String>() ?? const [];
  }

  @override
  Future<List<TajweedRule>> getRules() async {
    var bookmarked = const <String>[];
    try {
      bookmarked = await _bookmarkedIds().timeout(const Duration(seconds: 6));
    } catch (_) {
      // Offline, or no Firebase: the rules themselves need neither.
    }
    return tajweedRules.map((r) => r.copyWith(isBookmarked: bookmarked.contains(r.id))).toList();
  }

  @override
  Future<List<TajweedRule>> getSavedRules() async {
    final bookmarked = await _bookmarkedIds();
    return [
      for (final r in tajweedRules)
        if (bookmarked.contains(r.id)) r.copyWith(isBookmarked: true),
    ];
  }

  @override
  Future<TajweedRule> getRuleById(String id) async {
    final rules = await getRules();
    return rules.firstWhere((r) => r.id == id, orElse: () => rules.first);
  }

  @override
  Future<void> setBookmark(String id, bool saved) => _doc.set({
        'bookmarkedRuleIds': saved ? FieldValue.arrayUnion([id]) : FieldValue.arrayRemove([id]),
      }, SetOptions(merge: true));

  @override
  Future<void> markRead(String id) => _doc.set({
        'readRuleIds': FieldValue.arrayUnion([id]),
      }, SetOptions(merge: true));
}

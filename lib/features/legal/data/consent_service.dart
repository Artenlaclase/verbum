import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/legal_documents.dart';

/// Estado local de consentimiento legal y comunicaciones (aislado por UID).
/// La autoridad oficial de registro reside en backend (`users/{uid}/legal_consents/current`
/// y `users/{uid}/communication_preferences/current`, solo lectura para el cliente).
class UserConsentState {
  final bool acceptedTerms;
  final bool readPrivacy;
  final bool newsletterOptIn;
  final String documentsVersion;
  final DateTime? updatedAt;
  final bool deletionRequested;

  const UserConsentState({
    this.acceptedTerms = false,
    this.readPrivacy = false,
    this.newsletterOptIn = false,
    this.documentsVersion = '',
    this.updatedAt,
    this.deletionRequested = false,
  });

  bool get hasAcceptedCurrentLegal =>
      acceptedTerms &&
      readPrivacy &&
      documentsVersion == LegalDocumentVersions.currentVersion;

  UserConsentState copyWith({
    bool? acceptedTerms,
    bool? readPrivacy,
    bool? newsletterOptIn,
    String? documentsVersion,
    DateTime? updatedAt,
    bool? deletionRequested,
  }) {
    return UserConsentState(
      acceptedTerms: acceptedTerms ?? this.acceptedTerms,
      readPrivacy: readPrivacy ?? this.readPrivacy,
      newsletterOptIn: newsletterOptIn ?? this.newsletterOptIn,
      documentsVersion: documentsVersion ?? this.documentsVersion,
      updatedAt: updatedAt ?? this.updatedAt,
      deletionRequested: deletionRequested ?? this.deletionRequested,
    );
  }

  Map<String, dynamic> toMap() => {
        'acceptedTerms': acceptedTerms,
        'readPrivacy': readPrivacy,
        'newsletterOptIn': newsletterOptIn,
        'documentsVersion': documentsVersion,
        'updatedAt': updatedAt?.toIso8601String(),
        'deletionRequested': deletionRequested,
      };

  factory UserConsentState.fromMap(Map<String, dynamic> map) => UserConsentState(
        acceptedTerms: map['acceptedTerms'] == true,
        readPrivacy: map['readPrivacy'] == true,
        newsletterOptIn: map['newsletterOptIn'] == true,
        documentsVersion: (map['documentsVersion'] as String?) ?? '',
        updatedAt: map['updatedAt'] is String
            ? DateTime.tryParse(map['updatedAt'] as String)
            : null,
        deletionRequested: map['deletionRequested'] == true,
      );
}

class ConsentPreferencesStore {
  ConsentPreferencesStore._();

  static String _key(String? uid) {
    final scope = (uid == null || uid.trim().isEmpty) ? 'local' : uid.trim();
    return 'verbum_legal_consent_v1_$scope';
  }

  static Future<UserConsentState> load({required String? uid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid));
      if (raw == null || raw.isEmpty) return const UserConsentState();
      return UserConsentState.fromMap(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const UserConsentState();
    }
  }

  static Future<void> save({
    required String? uid,
    required UserConsentState state,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(uid), jsonEncode(state.toMap()));
  }
}

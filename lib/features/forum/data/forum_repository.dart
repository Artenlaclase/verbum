import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/services/auth_service.dart';
import '../models/forum_models.dart';

class ForumRepository {
  static final ForumRepository instance = ForumRepository._();
  ForumRepository._();

  static const List<String> allowedCategories = [
    'Oración',
    'Reflexión',
    'Preguntas Bíblicas',
    'Testimonios',
    'Comunidad',
  ];

  static const int minTitleLength = 3;
  static const int maxTitleLength = 140;
  static const int minContentLength = 5;
  static const int maxContentLength = 4000;
  static const int maxReplyLength = 2000;

  static const Duration _topicCooldown = Duration(seconds: 10);
  static const Duration _replyCooldown = Duration(seconds: 3);

  DateTime? _lastTopicAt;
  DateTime? _lastReplyAt;

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _topicsCollection =>
      _db.collection('forum_topics');

  CollectionReference<Map<String, dynamic>> get _reportsCollection =>
      _db.collection('forum_reports');

  /// Stream de todos los temas ordenados por fecha de creación descendente.
  Stream<List<ForumTopic>> getTopicsStream({String? categoria}) {
    Query<Map<String, dynamic>> query = _topicsCollection;

    if (categoria != null && categoria != 'Todos') {
      query = query.where('categoria', isEqualTo: categoria);
    } else {
      query = query.orderBy('fecha_creacion', descending: true);
    }

    return query.snapshots().map((snapshot) {
      final list = snapshot.docs
          .map((doc) => ForumTopic.fromMap(doc.id, doc.data()))
          .toList();
      // Ordenamiento en memoria para no requerir índice compuesto en Firestore
      list.sort((a, b) => b.fechaCreacion.compareTo(a.fechaCreacion));
      return list;
    });
  }

  /// Stream reactivo de un tema individual (para reflejar likes y contador en tiempo real).
  Stream<ForumTopic?> watchTopic(String topicId) {
    return _topicsCollection.doc(topicId).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) return null;
      return ForumTopic.fromMap(snap.id, snap.data()!);
    });
  }

  /// Crear un nuevo tema con validación estricta de contenido y límite de frecuencia.
  Future<String> createTopic({
    required String titulo,
    required String contenido,
    required String categoria,
    required String autorNombre,
    required String autorAvatar,
  }) async {
    final user = AuthService.instance.currentUser;
    if (user == null) {
      throw Exception('Debes iniciar sesión para publicar en el foro.');
    }

    final cleanTitle = titulo.trim();
    final cleanContent = contenido.trim();

    if (cleanTitle.length < minTitleLength || cleanTitle.length > maxTitleLength) {
      throw Exception(
        'El título debe tener entre $minTitleLength y $maxTitleLength caracteres.',
      );
    }
    if (cleanContent.length < minContentLength ||
        cleanContent.length > maxContentLength) {
      throw Exception(
        'El mensaje debe tener entre $minContentLength y $maxContentLength caracteres.',
      );
    }
    if (!allowedCategories.contains(categoria)) {
      throw Exception('Categoría no permitida.');
    }

    final now = DateTime.now();
    if (_lastTopicAt != null && now.difference(_lastTopicAt!) < _topicCooldown) {
      throw Exception('Por favor espera unos segundos antes de publicar otro tema.');
    }

    final topic = ForumTopic(
      id: '',
      titulo: cleanTitle,
      contenido: cleanContent,
      autorUid: user.uid,
      autorNombre: autorNombre.trim().isNotEmpty
          ? autorNombre.trim()
          : (user.displayName ?? 'Lector Verbum'),
      autorAvatar: autorAvatar,
      categoria: categoria,
      fechaCreacion: now,
      respuestasCount: 0,
      likes: const [],
    );

    final docRef = await _topicsCollection.add(topic.toMap());
    _lastTopicAt = now;
    return docRef.id;
  }

  /// Alternar bendición / me gusta de forma atómica usando arrayUnion / arrayRemove.
  Future<void> toggleLike(String topicId, {bool? currentlyLiked}) async {
    final uid = AuthService.instance.uid;
    if (uid == null) return;

    final docRef = _topicsCollection.doc(topicId);
    bool isLiked;
    if (currentlyLiked != null) {
      isLiked = currentlyLiked;
    } else {
      final snap = await docRef.get();
      if (!snap.exists) return;
      final likes = List<String>.from(snap.data()?['likes'] as List? ?? []);
      isLiked = likes.contains(uid);
    }

    await docRef.update({
      'likes': isLiked
          ? FieldValue.arrayRemove([uid])
          : FieldValue.arrayUnion([uid]),
    });
  }

  /// Obtener stream de respuestas de un tema específico.
  Stream<List<ForumReply>> getRepliesStream(String topicId) {
    return _topicsCollection
        .doc(topicId)
        .collection('replies')
        .orderBy('fecha_creacion', descending: false)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => ForumReply.fromMap(doc.id, doc.data()))
          .toList();
    });
  }

  /// Añadir una respuesta a un tema con validación y cooldown anti-spam.
  Future<void> addReply({
    required String topicId,
    required String contenido,
    required String autorNombre,
    required String autorAvatar,
  }) async {
    final user = AuthService.instance.currentUser;
    if (user == null) {
      throw Exception('Debes iniciar sesión para responder.');
    }

    final cleanContent = contenido.trim();
    if (cleanContent.isEmpty || cleanContent.length > maxReplyLength) {
      throw Exception(
        'La respuesta debe tener entre 1 y $maxReplyLength caracteres.',
      );
    }

    final now = DateTime.now();
    if (_lastReplyAt != null && now.difference(_lastReplyAt!) < _replyCooldown) {
      throw Exception('Espera un momento antes de enviar otra respuesta.');
    }

    final reply = ForumReply(
      id: '',
      topicId: topicId,
      contenido: cleanContent,
      autorUid: user.uid,
      autorNombre: autorNombre.trim().isNotEmpty
          ? autorNombre.trim()
          : (user.displayName ?? 'Lector Verbum'),
      autorAvatar: autorAvatar,
      fechaCreacion: now,
    );

    final repliesCol = _topicsCollection.doc(topicId).collection('replies');
    final replyRef = repliesCol.doc();

    // WriteBatch atómico: crea la respuesta e incrementa el contador vinculado a replyRef.id
    // (exigido por firestore.rules mediante existsAfter/getAfter para impedir manipulación directa)
    final batch = _db.batch();
    batch.set(replyRef, reply.toMap());
    batch.update(_topicsCollection.doc(topicId), {
      'respuestas_count': FieldValue.increment(1),
      'last_reply_id': replyRef.id,
    });
    await batch.commit();
    _lastReplyAt = now;
  }

  /// Reportar un tema o respuesta para revisión de moderación.
  Future<void> reportContent({
    required String topicId,
    String? replyId,
    required String motivo,
  }) async {
    final user = AuthService.instance.currentUser;
    if (user == null) {
      throw Exception('Debes iniciar sesión para reportar contenido.');
    }
    final cleanMotivo = motivo.trim();
    if (cleanMotivo.length < 3 || cleanMotivo.length > 500) {
      throw Exception('Indica brevemente el motivo del reporte (mín. 3 caracteres).');
    }

    await _reportsCollection.add({
      'topic_id': topicId,
      'reply_id': ?replyId,
      'reporter_uid': user.uid,
      'motivo': cleanMotivo,
      'estado': 'pendiente',
      'fecha_reporte': DateTime.now().toIso8601String(),
    });
  }

  /// Eliminar un tema propio y limpiar sus respuestas asociadas.
  Future<void> deleteTopic(String topicId, String autorUid) async {
    final user = AuthService.instance.currentUser;
    if (user == null || user.uid != autorUid) {
      throw Exception('No tienes permiso para eliminar este tema.');
    }

    // Limpiar respuestas propias o si tiene permisos, luego eliminar tema
    try {
      final repliesSnap =
          await _topicsCollection.doc(topicId).collection('replies').get();
      for (final doc in repliesSnap.docs) {
        if (doc.data()['autor_uid'] == user.uid) {
          await doc.reference.delete();
        }
      }
    } catch (_) {}

    await _topicsCollection.doc(topicId).delete();
  }
}

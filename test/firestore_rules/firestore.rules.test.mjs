import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
  increment,
  arrayUnion,
  arrayRemove,
} = require('firebase/firestore');

const PROJECT_ID = 'demo-verbum';
const FIRESTORE_PORT = Number(process.env.FIRESTORE_EMULATOR_PORT || 8085);
const RULES_PATH = path.resolve('../../firestore.rules');

let testEnv;

test.before(async () => {
  // Asegurar que nunca se conecte a producción
  assert.ok(PROJECT_ID.startsWith('demo-'), 'El proyecto de pruebas debe usar prefijo demo-');
  const rules = fs.readFileSync(RULES_PATH, 'utf8');
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      host: '127.0.0.1',
      port: FIRESTORE_PORT,
      rules,
    },
  });
});

test.after(async () => {
  if (testEnv) await testEnv.cleanup();
});

test.beforeEach(async () => {
  await testEnv.clearFirestore();
  // Usuarios base de pruebas 1-14 con consentimiento legal vigente registrado por backend.
  // Los usuarios creados directo sin consentimiento (ej. charlie_direct en Test 15) NO se siembran aquí.
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    for (const uid of ['alice', 'bob', 'mod1', 'admin1']) {
      await setDoc(doc(adminDb, `users/${uid}/legal_consents/current`), {
        uid,
        acceptedTerms: true,
        readPrivacy: true,
        documentsVersion: '2026.1',
        serverTimestamp: '2026-12-09T00:00:00.000Z',
      });
    }
  });
});

test('1. Acceso sin autenticación denegado en usuarios, foro y reportes', async () => {
  const unauth = testEnv.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(unauth, 'users/alice')));
  await assertFails(getDoc(doc(unauth, 'forum_topics/t1')));
  await assertFails(setDoc(doc(unauth, 'forum_topics/t1'), { titulo: 'Hola' }));
  await assertFails(setDoc(doc(unauth, 'forum_reports/r1'), { motivo: 'spam' }));
});

test('2. Aislamiento estricto: usuario no puede leer ni escribir datos de otro usuario', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/bob/passages/p1'), { titulo: 'Privado' });
  });

  const alice = testEnv.authenticatedContext('alice').firestore();
  await assertFails(getDoc(doc(alice, 'users/bob/passages/p1')));
  await assertFails(setDoc(doc(alice, 'users/bob/passages/p2'), { titulo: 'Hack' }));
  await assertSucceeds(setDoc(doc(alice, 'users/alice/passages/p1'), { titulo: 'Mío' }));
});

test('3. Entitlements y transacciones son SOLO LECTURA para el dueño', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await setDoc(doc(adminDb, 'users/alice/entitlements/current'), {
      tier: 'camino_abierto',
      status: 'active',
    });
    await setDoc(doc(adminDb, 'users/alice/transactions/tx1'), {
      grossAmount: 3990,
    });
  });

  const alice = testEnv.authenticatedContext('alice').firestore();
  await assertSucceeds(getDoc(doc(alice, 'users/alice/entitlements/current')));
  await assertSucceeds(getDoc(doc(alice, 'users/alice/transactions/tx1')));

  // Escritura directa bloqueada
  await assertFails(setDoc(doc(alice, 'users/alice/entitlements/current'), {
    tier: 'custodio',
    status: 'active',
  }));
  await assertFails(setDoc(doc(alice, 'users/alice/transactions/tx2'), {
    grossAmount: 99999,
  }));
});

test('4. Bloqueo de escalación de privilegios vía perfil o preferencias', async () => {
  const alice = testEnv.authenticatedContext('alice').firestore();

  // Perfil normal permitido
  await assertSucceeds(setDoc(doc(alice, 'users/alice/data/profile'), {
    nombre: 'Alicia',
    preferencias: { fontSize: 18, themeMode: 'dark' },
  }));

  // Intentar inyectar esCustodio o role bloqueado
  await assertFails(setDoc(doc(alice, 'users/alice/data/profile'), {
    nombre: 'Alicia',
    preferencias: { esCustodio: true },
  }));
  await assertFails(setDoc(doc(alice, 'users/alice'), {
    nombre: 'Alicia',
    tier: 'custodio',
  }));
});

test('5. Foro: validación de autoría, tipos, longitudes y categorías', async () => {
  const alice = testEnv.authenticatedContext('alice').firestore();

  // Tema válido permitido
  await assertSucceeds(setDoc(doc(alice, 'forum_topics/t1'), {
    titulo: 'Petición de oración por paz',
    contenido: 'Oremos por nuestras familias esta semana.',
    autor_uid: 'alice',
    categoria: 'Oración',
    respuestas_count: 0,
    likes: [],
  }));

  // Suplantación de autor_uid denegada
  await assertFails(setDoc(doc(alice, 'forum_topics/t2'), {
    titulo: 'Tema falso',
    contenido: 'Contenido cualquiera de prueba.',
    autor_uid: 'bob',
    categoria: 'Oración',
    respuestas_count: 0,
    likes: [],
  }));

  // Categoría no permitida denegada
  await assertFails(setDoc(doc(alice, 'forum_topics/t3'), {
    titulo: 'Tema inválido',
    contenido: 'Contenido cualquiera de prueba.',
    autor_uid: 'alice',
    categoria: 'SpamComercial',
    respuestas_count: 0,
    likes: [],
  }));

  // Título demasiado corto o tipo inválido denegado
  await assertFails(setDoc(doc(alice, 'forum_topics/t4'), {
    titulo: 'Hi',
    contenido: 'Contenido válido largo.',
    autor_uid: 'alice',
    categoria: 'Comunidad',
    respuestas_count: 0,
    likes: [],
  }));

  // Likes iniciales no vacíos denegados
  await assertFails(setDoc(doc(alice, 'forum_topics/t5'), {
    titulo: 'Tema con likes falsos',
    contenido: 'Contenido válido largo.',
    autor_uid: 'alice',
    categoria: 'Comunidad',
    respuestas_count: 0,
    likes: ['alice'],
  }));
});

test('6. Foro: protección de likes (solo toggle del propio UID)', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'forum_topics/t1'), {
      titulo: 'Reflexión del Salmo 23',
      contenido: 'El Señor es mi pastor, nada me faltará.',
      autor_uid: 'alice',
      categoria: 'Reflexión',
      respuestas_count: 0,
      likes: ['alice'],
    });
  });

  const bob = testEnv.authenticatedContext('bob').firestore();
  const topicRef = doc(bob, 'forum_topics/t1');

  // Bob puede añadir su propio like
  await assertSucceeds(updateDoc(topicRef, { likes: arrayUnion('bob') }));
  // Bob puede quitar su propio like
  await assertSucceeds(updateDoc(topicRef, { likes: arrayRemove('bob') }));
  // Bob NO puede quitar el like de Alice ni inyectar el UID de Charlie
  await assertFails(updateDoc(topicRef, { likes: [] }));
  await assertFails(updateDoc(topicRef, { likes: ['alice', 'charlie'] }));
});

test('7. Foro: respuestas_count NO puede incrementarse sin crear una respuesta atómica válida', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'forum_topics/t1'), {
      titulo: 'Estudio de Romanos 8',
      contenido: '¿Cómo entienden Romanos 8:28 en comunidad?',
      autor_uid: 'alice',
      categoria: 'Preguntas Bíblicas',
      respuestas_count: 0,
      likes: [],
    });
  });

  const bob = testEnv.authenticatedContext('bob').firestore();
  const topicRef = doc(bob, 'forum_topics/t1');

  // Incremento directo sin respuesta -> DENEGADO
  await assertFails(updateDoc(topicRef, { respuestas_count: increment(1) }));
  // Incremento con replyId inexistente -> DENEGADO
  await assertFails(updateDoc(topicRef, {
    respuestas_count: increment(1),
    last_reply_id: 'fake_reply_12345',
  }));

  // WriteBatch atómico creando respuesta válida + incremento +1 -> PERMITIDO
  const replyId = 'reply_valid_0001';
  const batch = writeBatch(bob);
  batch.set(doc(bob, `forum_topics/t1/replies/${replyId}`), {
    topic_id: 't1',
    autor_uid: 'bob',
    contenido: 'Gran pasaje sobre la providencia de Dios.',
  });
  batch.update(topicRef, {
    respuestas_count: increment(1),
    last_reply_id: replyId,
  });
  await assertSucceeds(batch.commit());

  // Reutilizar el mismo replyId para inflar contador -> DENEGADO
  await assertFails(updateDoc(topicRef, {
    respuestas_count: increment(1),
    last_reply_id: replyId,
  }));
});

test('8. Configuración administrativa, reportes y moderación RBAC', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await setDoc(doc(adminDb, 'config/sostenimiento'), {
      paymentsEnabled: false,
      tiersCLP: [1990, 3990, 6990],
    });
    await setDoc(doc(adminDb, 'forum_topics/t1'), {
      titulo: 'Tema para moderar',
      contenido: 'Contenido reportado.',
      autor_uid: 'alice',
      categoria: 'Comunidad',
      respuestas_count: 0,
      likes: [],
    });
  });

  const bob = testEnv.authenticatedContext('bob').firestore();
  const moderator = testEnv.authenticatedContext('mod1', { role: 'moderator' }).firestore();

  // config/sostenimiento: lectura permitida, escritura bloqueada a clientes
  await assertSucceeds(getDoc(doc(bob, 'config/sostenimiento')));
  await assertFails(setDoc(doc(bob, 'config/sostenimiento'), { paymentsEnabled: true }));

  // Reportes: Bob crea con su reporter_uid, pero NO puede leer reportes
  await assertSucceeds(setDoc(doc(bob, 'forum_reports/r1'), {
    topic_id: 't1',
    reporter_uid: 'bob',
    motivo: 'Contenido fuera de tema',
  }));
  await assertFails(getDoc(doc(bob, 'forum_reports/r1')));

  // Moderador SÍ puede leer reportes y eliminar tema de tercero
  await assertSucceeds(getDoc(doc(moderator, 'forum_reports/r1')));
  await assertFails(deleteDoc(doc(bob, 'forum_topics/t1')));
  await assertSucceeds(deleteDoc(doc(moderator, 'forum_topics/t1')));
});

test('9. Identidad canónica en highlights: valida UID, campos v2, coherencia de docId y separa Salmos 101:1 vs Proverbios 1:1', async () => {
  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();

  const psalmPayload = {
    uid: 'alice',
    remote_id: 'hl_RVR09_19_101_1',
    canonical_key: 'RVR09:19:101:1',
    edition_code: 'RVR09',
    schema_version: 2,
    libro_id: 19,
    capitulo: 101,
    versiculo: 1,
    versiculo_id: 2001001,
    color: '#FFEB3B',
  };
  const provPayload = {
    uid: 'alice',
    remote_id: 'hl_RVR09_20_1_1',
    canonical_key: 'RVR09:20:1:1',
    edition_code: 'RVR09',
    schema_version: 2,
    libro_id: 20,
    capitulo: 1,
    versiculo: 1,
    versiculo_id: 2001001,
    color: '#4CAF50',
  };

  // Positivos: Salmos 101:1 y Proverbios 1:1 con docId determinista coherente
  await assertSucceeds(setDoc(doc(alice, 'users/alice/highlights/hl_RVR09_19_101_1'), psalmPayload));
  await assertSucceeds(setDoc(doc(alice, 'users/alice/highlights/hl_RVR09_20_1_1'), provPayload));

  // Positivo: actualizar solo color conservando la identidad intacta
  await assertSucceeds(updateDoc(doc(alice, 'users/alice/highlights/hl_RVR09_19_101_1'), {
    color: '#2196F3',
  }));

  // Negativo: docId incoherente con la identidad canónica -> DENEGADO
  await assertFails(setDoc(doc(alice, 'users/alice/highlights/hl_RVR09_20_1_1'), psalmPayload));
  await assertFails(setDoc(doc(alice, 'users/alice/highlights/hl_v_2001001'), {
    ...psalmPayload,
    remote_id: 'hl_v_2001001',
  }));

  // Negativo: schema_version != 2 o edition_code inválido o canonical_key incoherente -> DENEGADO
  await assertFails(setDoc(doc(alice, 'users/alice/highlights/hl_RVR09_1_1_1'), {
    uid: 'alice',
    canonical_key: 'RVR09:1:1:1',
    edition_code: 'RVR09',
    schema_version: 1,
    libro_id: 1,
    capitulo: 1,
    versiculo: 1,
    color: '#FFEB3B',
  }));
  await assertFails(setDoc(doc(alice, 'users/alice/highlights/hl_RVR09_1_1_1'), {
    uid: 'alice',
    canonical_key: 'RVR09:1:1:2',
    edition_code: 'RVR09',
    schema_version: 2,
    libro_id: 1,
    capitulo: 1,
    versiculo: 1,
    color: '#FFEB3B',
  }));

  // Negativo: Bob no puede leer ni escribir subrayados de Alice (ni inyectar uid ajeno)
  await assertFails(getDoc(doc(bob, 'users/alice/highlights/hl_RVR09_19_101_1')));
  await assertFails(setDoc(doc(bob, 'users/bob/highlights/hl_RVR09_19_101_1'), psalmPayload));
});

test('10. Identidad canónica en notes: permite editar contenido pero impide modificar identidad o acceder a otro usuario', async () => {
  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();

  const noteRef = doc(alice, 'users/alice/notes/note_psalm_1');
  await assertSucceeds(setDoc(noteRef, {
    uid: 'alice',
    remote_id: 'note_psalm_1',
    canonical_key: 'RVR09:19:101:1',
    edition_code: 'RVR09',
    schema_version: 2,
    libro_id: 19,
    capitulo: 101,
    versiculo: 1,
    contenido: 'Primera reflexión sobre Salmos 101:1',
  }));

  // Positivo: editar contenido manteniendo exactamente la misma identidad
  await assertSucceeds(updateDoc(noteRef, {
    contenido: 'Reflexión editada sobre Salmos 101:1',
  }));

  // Negativo: intentar cambiar la identidad de una nota existente (de Salmos 101:1 a Proverbios 1:1) -> DENEGADO
  await assertFails(updateDoc(noteRef, {
    canonical_key: 'RVR09:20:1:1',
    libro_id: 20,
    capitulo: 1,
    versiculo: 1,
  }));

  // Negativo: intentar cambiar edition_code de una nota existente -> DENEGADO
  await assertFails(updateDoc(noteRef, {
    canonical_key: 'KJV:19:101:1',
    edition_code: 'KJV',
  }));

  // Negativo: Bob no puede leer ni editar notas de Alice
  await assertFails(getDoc(doc(bob, 'users/alice/notes/note_psalm_1')));
  await assertFails(updateDoc(doc(bob, 'users/alice/notes/note_psalm_1'), { contenido: 'Hack' }));
});

test('11. Documentos históricos autorizados: conserva lectura pero bloquea nuevas escrituras o mutaciones ambiguas', async () => {
  // Sembrar documentos históricos v1 sin canonical_key con privilegios de administrador de prueba
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await setDoc(doc(adminDb, 'users/alice/highlights/hl_v_2001001'), {
      perfil_id: 1,
      versiculo_id: 2001001,
      color: '#FFEB3B',
    });
    await setDoc(doc(adminDb, 'users/alice/notes/note_legacy_ambig'), {
      perfil_id: 1,
      versiculo_id: 2001001,
      contenido: 'Nota histórica ambigua',
    });
  });

  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();

  // Positivo: Alice puede leer sus propios documentos históricos
  await assertSucceeds(getDoc(doc(alice, 'users/alice/highlights/hl_v_2001001')));
  await assertSucceeds(getDoc(doc(alice, 'users/alice/notes/note_legacy_ambig')));

  // Negativo: Bob no puede leer documentos históricos de Alice
  await assertFails(getDoc(doc(bob, 'users/alice/highlights/hl_v_2001001')));
  await assertFails(getDoc(doc(bob, 'users/alice/notes/note_legacy_ambig')));

  // Negativo: Alice NO puede crear nuevas anotaciones ambiguas sin identidad canónica v2
  await assertFails(setDoc(doc(alice, 'users/alice/highlights/hl_v_2001002'), {
    uid: 'alice',
    versiculo_id: 2001002,
    color: '#FFEB3B',
  }));
  await assertFails(setDoc(doc(alice, 'users/alice/notes/note_new_ambig'), {
    uid: 'alice',
    versiculo_id: 2001001,
    contenido: 'Intento de escritura ambigua',
  }));

  // Negativo: Alice NO puede mutar un documento histórico ambiguo desde cliente
  await assertFails(updateDoc(doc(alice, 'users/alice/notes/note_legacy_ambig'), {
    contenido: 'Editando histórica ambigua',
  }));
});

test('12. Pasajes discontinuos en passages: valida verse_keys, inmutabilidad, tombstones, históricos y bloqueo de accesos no autorizados', async () => {
  const unauth = testEnv.unauthenticatedContext().firestore();
  const alice = testEnv.authenticatedContext('alice').firestore();
  const bob = testEnv.authenticatedContext('bob').firestore();

  // Sembrar pasaje histórico v1 sin verse_keys ni uid/edition_code
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/alice/passages/psg_hist_legacy'), {
      titulo: 'Salmo 23 histórico',
      referencia_inicio: 'Sal 23:1',
      referencia_fin: 'Sal 23:6',
      libro_id: 19,
      capitulo_inicio: 23,
      versiculo_inicio: 1,
      capitulo_fin: 23,
      versiculo_fin: 6,
      texto_snapshot: 'JEHOVÁ es mi pastor...',
    });
  });

  // Positivo: Alice lee y actualiza su pasaje histórico continuo
  await assertSucceeds(getDoc(doc(alice, 'users/alice/passages/psg_hist_legacy')));
  await assertSucceeds(updateDoc(doc(alice, 'users/alice/passages/psg_hist_legacy'), {
    titulo: 'Salmo 23 histórico editado',
  }));
  // Negativo: Alice NO puede eliminar físicamente un pasaje histórico -> debe usar soft-delete
  await assertFails(deleteDoc(doc(alice, 'users/alice/passages/psg_hist_legacy')));
  // Positivo: soft-delete lógico del pasaje histórico permitido
  await assertSucceeds(setDoc(doc(alice, 'users/alice/passages/psg_hist_legacy'), {
    uid: 'alice',
    remote_id: 'psg_hist_legacy',
    deleted: true,
    deleted_at: '2026-12-07T16:05:00.000Z',
  }, { merge: true }));
  // Negativo: tras soft-delete del histórico, tampoco puede eliminarse físicamente ni resucitarse
  await assertFails(deleteDoc(doc(alice, 'users/alice/passages/psg_hist_legacy')));
  await assertFails(updateDoc(doc(alice, 'users/alice/passages/psg_hist_legacy'), { deleted: false }));

  // Positivo: Alice crea pasaje discontinuo válido Salmos 23:1-2,4-6
  const discontRef = doc(alice, 'users/alice/passages/psg_sal23_discont');
  const validDiscontPayload = {
    uid: 'alice',
    remote_id: 'psg_sal23_discont',
    titulo: 'El Buen Pastor',
    referencia_inicio: 'Sal 23:1',
    referencia_fin: 'Sal 23:6',
    libro_id: 19,
    capitulo_inicio: 23,
    versiculo_inicio: 1,
    capitulo_fin: 23,
    versiculo_fin: 6,
    edition_code: 'RVR09',
    schema_version: 2,
    canonical_start_key: 'RVR09:19:23:1',
    canonical_end_key: 'RVR09:19:23:6',
    verse_keys: [
      'RVR09:19:23:1',
      'RVR09:19:23:2',
      'RVR09:19:23:4',
      'RVR09:19:23:5',
      'RVR09:19:23:6',
    ],
    texto_snapshot: '1 JEHOVÁ es mi pastor...',
    deleted: false,
  };
  await assertSucceeds(setDoc(discontRef, validDiscontPayload));

  // Positivo: Alice actualiza el mismo pasaje retirando otro versículo (Sal 23:1-2,4-5)
  await assertSucceeds(updateDoc(discontRef, {
    referencia_fin: 'Sal 23:5',
    versiculo_fin: 5,
    canonical_end_key: 'RVR09:19:23:5',
    verse_keys: [
      'RVR09:19:23:1',
      'RVR09:19:23:2',
      'RVR09:19:23:4',
      'RVR09:19:23:5',
    ],
  }));

  // Negativo: escritura directa no autenticada o de otro usuario (Bob) -> DENEGADO
  await assertFails(setDoc(doc(unauth, 'users/alice/passages/psg_unauth'), validDiscontPayload));
  await assertFails(getDoc(doc(bob, 'users/alice/passages/psg_sal23_discont')));
  await assertFails(updateDoc(doc(bob, 'users/alice/passages/psg_sal23_discont'), { titulo: 'Hack' }));
  await assertFails(deleteDoc(doc(bob, 'users/alice/passages/psg_sal23_discont')));

  // Negativo: verse_keys vacío, tipo inválido (string), > 200 elementos o extremos incoherentes -> DENEGADO
  await assertFails(setDoc(doc(alice, 'users/alice/passages/psg_empty'), {
    ...validDiscontPayload,
    remote_id: 'psg_empty',
    verse_keys: [],
  }));
  await assertFails(setDoc(doc(alice, 'users/alice/passages/psg_bad_type'), {
    ...validDiscontPayload,
    remote_id: 'psg_bad_type',
    verse_keys: 'RVR09:19:23:1',
  }));
  const tooManyKeys = Array.from({ length: 201 }, (_, i) => `RVR09:19:119:${(i % 176) + 1}`);
  await assertFails(setDoc(doc(alice, 'users/alice/passages/psg_too_many'), {
    ...validDiscontPayload,
    remote_id: 'psg_too_many',
    canonical_start_key: tooManyKeys[0],
    canonical_end_key: tooManyKeys[200],
    verse_keys: tooManyKeys,
  }));
  await assertFails(setDoc(doc(alice, 'users/alice/passages/psg_bad_book'), {
    ...validDiscontPayload,
    remote_id: 'psg_bad_book',
    canonical_end_key: 'RVR09:20:1:1',
    verse_keys: ['RVR09:19:23:1', 'RVR09:20:1:1'],
  }));

  // Negativo: alterar uid, remote_id o edition_code en documento existente -> DENEGADO
  await assertFails(updateDoc(discontRef, { uid: 'bob' }));
  await assertFails(updateDoc(discontRef, { remote_id: 'otro_id' }));
  await assertFails(updateDoc(discontRef, { edition_code: 'KJV' }));

  // Negativo: cliente antiguo sobrescribiendo sin verse_keys (intentando eliminarlo) -> DENEGADO
  const { verse_keys: _omitted, ...legacyOverwritePayload } = validDiscontPayload;
  await assertFails(setDoc(discontRef, legacyOverwritePayload));

  // Negativo: Alice NO puede eliminar físicamente un pasaje activo -> DENEGADO
  await assertFails(deleteDoc(discontRef));

  // Positivo: soft-delete (tombstone deleted: true) permitido sobre pasaje activo
  await assertSucceeds(setDoc(discontRef, {
    uid: 'alice',
    remote_id: 'psg_sal23_discont',
    deleted: true,
    deleted_at: '2026-12-07T16:00:00.000Z',
    updated_at: '2026-12-07T16:00:00.000Z',
  }, { merge: true }));

  // Negativo: Alice NO puede eliminar físicamente el tombstone para intentar recrearlo -> DENEGADO
  await assertFails(deleteDoc(discontRef));

  // Negativo: intentar resucitar (recreación setDoc o actualización tardía updateDoc) un documento con deleted: true -> DENEGADO
  await assertFails(updateDoc(discontRef, { deleted: false, titulo: 'Resucitado' }));
  await assertFails(setDoc(discontRef, validDiscontPayload));
  await assertFails(setDoc(discontRef, validDiscontPayload, { merge: true }));
});

test('13. Panel de Administración (Etapa 5): auditoría solo lectura para admin/mod, escritura bloqueada desde cliente y privacidad estricta de notas/subrayados/pasajes', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'admin_audit_logs', 'audit_1'), {
      action: 'grant_custodio',
      actorUid: 'admin_1',
      actorRole: 'admin',
      targetId: 'alice',
    });
    await setDoc(doc(db, 'admin_system_incidents', 'inc_1'), {
      severity: 'info',
      subsystem: 'sync',
      summary: 'Chequeo de prueba',
    });
    await setDoc(doc(db, 'users', 'alice', 'notes', 'note_priv_1'), {
      uid: 'alice',
      contenido: 'Nota espiritual privada',
    });
    await setDoc(doc(db, 'users', 'alice', 'highlights', 'hl_RVR09_19_23_4'), {
      uid: 'alice',
      color: '#D8B451',
    });
    await setDoc(doc(db, 'users', 'alice', 'passages', 'pas_priv_1'), {
      uid: 'alice',
      referencia_inicio: 'Salmos 23:4',
    });
  });

  const regularDb = testEnv.authenticatedContext('bob').firestore();
  const modDb = testEnv.authenticatedContext('mod_1', { role: 'moderator' }).firestore();
  const adminDb = testEnv.authenticatedContext('admin_1', { role: 'admin' }).firestore();

  // Usuario regular NO puede leer ni escribir auditoría ni incidencias
  await assertFails(getDoc(doc(regularDb, 'admin_audit_logs', 'audit_1')));
  await assertFails(setDoc(doc(regularDb, 'admin_audit_logs', 'audit_2'), { action: 'spoof' }));
  await assertFails(getDoc(doc(regularDb, 'admin_system_incidents', 'inc_1')));

  // Admin y moderador pueden LEER auditoría e incidencias, pero NUNCA escribir desde cliente
  await assertSucceeds(getDoc(doc(modDb, 'admin_audit_logs', 'audit_1')));
  await assertSucceeds(getDoc(doc(adminDb, 'admin_audit_logs', 'audit_1')));
  await assertSucceeds(getDoc(doc(adminDb, 'admin_system_incidents', 'inc_1')));
  await assertFails(setDoc(doc(adminDb, 'admin_audit_logs', 'audit_forged'), { action: 'forged' }));
  await assertFails(setDoc(doc(adminDb, 'admin_system_incidents', 'inc_forged'), { summary: 'forged' }));

  // Admin NO puede leer notas, subrayados ni pasajes privados de otros usuarios
  await assertFails(getDoc(doc(adminDb, 'users', 'alice', 'notes', 'note_priv_1')));
  await assertFails(getDoc(doc(adminDb, 'users', 'alice', 'highlights', 'hl_RVR09_19_23_4')));
  await assertFails(getDoc(doc(adminDb, 'users', 'alice', 'passages', 'pas_priv_1')));
});

test('14. Etapa 6.2 Privacidad y Comunicaciones: consentimientos, boletín y solicitudes de borrado son solo escritura backend', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users', 'alice', 'legal_consents', 'current'), {
      uid: 'alice',
      acceptedTerms: true,
      readPrivacy: true,
      documentsVersion: '2026.1',
    });
    await setDoc(doc(db, 'users', 'alice', 'communication_preferences', 'current'), {
      uid: 'alice',
      newsletterOptIn: false,
    });
    await setDoc(doc(db, 'newsletter_subscribers', 'alice'), {
      uid: 'alice',
      email: 'alice@demo.verbum',
      subscribed: false,
    });
    await setDoc(doc(db, 'community_campaigns', 'camp_1'), {
      subject: 'Boletín de prueba',
      status: 'draft',
    });
    await setDoc(doc(db, 'account_deletion_requests', 'alice'), {
      uid: 'alice',
      status: 'requested',
    });
  });

  const aliceDb = testEnv.authenticatedContext('alice').firestore();
  const bobDb = testEnv.authenticatedContext('bob').firestore();
  const adminDb = testEnv.authenticatedContext('admin_1', { role: 'admin' }).firestore();

  // Dueño puede leer sus propios consentimientos y solicitud de borrado, pero NO escribirlos
  await assertSucceeds(getDoc(doc(aliceDb, 'users', 'alice', 'legal_consents', 'current')));
  await assertSucceeds(getDoc(doc(aliceDb, 'users', 'alice', 'communication_preferences', 'current')));
  await assertSucceeds(getDoc(doc(aliceDb, 'account_deletion_requests', 'alice')));
  await assertFails(setDoc(doc(aliceDb, 'users', 'alice', 'legal_consents', 'current'), { acceptedTerms: false }));
  await assertFails(setDoc(doc(aliceDb, 'account_deletion_requests', 'alice'), { status: 'forged' }));

  // Otro usuario no puede leer consentimientos ni lista de suscriptores
  await assertFails(getDoc(doc(bobDb, 'users', 'alice', 'legal_consents', 'current')));
  await assertFails(getDoc(doc(bobDb, 'newsletter_subscribers', 'alice')));
  await assertFails(getDoc(doc(bobDb, 'community_campaigns', 'camp_1')));

  // Admin puede leer suscriptores/campañas, pero NO escribirlos desde cliente (solo Admin SDK)
  await assertSucceeds(getDoc(doc(adminDb, 'newsletter_subscribers', 'alice')));
  await assertSucceeds(getDoc(doc(adminDb, 'community_campaigns', 'camp_1')));
  await assertFails(setDoc(doc(adminDb, 'newsletter_subscribers', 'alice'), { subscribed: true }));
  await assertFails(setDoc(doc(adminDb, 'community_campaigns', 'camp_2'), { subject: 'forged' }));
});

test('15. Cierre RC1: cuenta directa en Firebase Auth sin consentimiento legal vigente no puede realizar operaciones privadas', async () => {
  const charlieDb = testEnv.authenticatedContext('charlie_direct').firestore();

  // Sin users/charlie_direct/legal_consents/current, TODA escritura privada es rechazada
  await assertFails(setDoc(doc(charlieDb, 'users', 'charlie_direct'), { displayName: 'Charlie' }));
  await assertFails(setDoc(doc(charlieDb, 'users', 'charlie_direct', 'history', 'h1'), { libro_id: 19 }));
  await assertFails(
    setDoc(doc(charlieDb, 'users', 'charlie_direct', 'notes', 'note_c1'), {
      remote_id: 'note_c1',
      uid: 'charlie_direct',
      canonical_key: 'RVR09:19:23:1',
      edition_code: 'RVR09',
      schema_version: 2,
      libro_id: 19,
      capitulo: 23,
      versiculo: 1,
      contenido: 'Intento sin consentimiento',
    }),
  );
  await assertFails(
    setDoc(doc(charlieDb, 'users', 'charlie_direct', 'highlights', 'hl_RVR09_19_23_1'), {
      uid: 'charlie_direct',
      canonical_key: 'RVR09:19:23:1',
      edition_code: 'RVR09',
      schema_version: 2,
      libro_id: 19,
      capitulo: 23,
      versiculo: 1,
      color: 'gold',
    }),
  );
  await assertFails(
    setDoc(doc(charlieDb, 'forum_topics', 'topic_unconsented'), {
      autor_uid: 'charlie_direct',
      titulo: 'Tema sin consentimiento',
      contenido: 'Contenido suficientemente largo',
      categoria: 'Reflexión',
      respuestas_count: 0,
      likes: [],
    }),
  );

  // Cuando el backend registra consentimiento vigente, se habilitan las operaciones privadas
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'users/charlie_direct/legal_consents/current'), {
      uid: 'charlie_direct',
      acceptedTerms: true,
      readPrivacy: true,
      documentsVersion: '2026.1',
      serverTimestamp: '2026-12-09T18:00:00.000Z',
    });
  });

  await assertSucceeds(setDoc(doc(charlieDb, 'users', 'charlie_direct'), { displayName: 'Charlie' }));
  await assertSucceeds(
    setDoc(doc(charlieDb, 'users', 'charlie_direct', 'notes', 'note_c1'), {
      remote_id: 'note_c1',
      uid: 'charlie_direct',
      canonical_key: 'RVR09:19:23:1',
      edition_code: 'RVR09',
      schema_version: 2,
      libro_id: 19,
      capitulo: 23,
      versiculo: 1,
      contenido: 'Nota válida tras consentimiento backend',
    }),
  );
});

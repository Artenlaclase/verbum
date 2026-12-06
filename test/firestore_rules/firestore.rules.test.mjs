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
      port: 8085,
      rules,
    },
  });
});

test.after(async () => {
  if (testEnv) await testEnv.cleanup();
});

test.beforeEach(async () => {
  await testEnv.clearFirestore();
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

# SEGURIDAD FIREBASE — VERBUM 2.0

## 1. Principios de Seguridad en Cloud Firestore

1. **Mínimo privilegio:** Cada usuario solo lee y escribe en su propio subárbol de datos personales.
2. **Inmutabilidad de permisos desde cliente:** `users/{uid}/entitlements/{docId}` y `organizations/{orgId}` son de **solo lectura** para el cliente. Solo Firebase Admin SDK (backend / Cloud Functions) puede escribirlos.
3. **Validación estricta de esquemas en reglas:** Tipos de datos, longitudes de texto, listas cerradas de categorías y verificación de `autor_uid == request.auth.uid`.
4. **Protección contra escalación en `users/{uid}/data/profile`:** Se prohíbe que `preferencias` otorgue derechos económicos (el cliente ignora `esCustodio` y lee únicamente `entitlements/current`).

---

## 2. Reglas de Seguridad Endurecidas (`firestore.rules` — Rama `verbum-2.0`)

> **Importante:** Las reglas actualizadas en `firestore.rules` se mantienen únicamente en el repositorio local en la rama `verbum-2.0` y **NO se han desplegado a producción**.

### Controles implementados en `firestore.rules`:
1. **Datos personales (`users/{userId}`):**
   - `users/{userId}/entitlements/{doc}`: `allow read: if isOwner(userId); allow write: if false;`
   - `users/{userId}/transactions/{txId}`: `allow read: if isOwner(userId); allow write: if false;`
   - Resto de colecciones de estudio (`data`, `passages`, `history`, `highlights`, `notes`): lectura/escritura únicamente para `isOwner(userId)` y bloqueando escritura directa sobre `entitlements` o `transactions`.
2. **Foro Fraterno (`forum_topics/{topicId}`):**
   - **Creación (`create`):** Requiere usuario autenticado, `autor_uid == request.auth.uid`, `titulo` (string 3–140 chars), `contenido` (string 5–4000 chars), `categoria` dentro de la lista blanca (`['Oración', 'Reflexión', 'Preguntas Bíblicas', 'Testimonios', 'Comunidad']`), `respuestas_count == 0`, `likes == []`.
   - **Actualización (`update`):**
     - *Autor:* Puede editar `titulo`, `contenido`, `categoria` sin cambiar `autor_uid`, `fecha_creacion`, `likes` ni `respuestas_count`.
     - *Likes por terceros:* Solo puede modificar `likes` agregando o quitando **exclusivamente su propio `request.auth.uid`** (verificado con `toSet().difference(...)` de tamaño 1 conteniendo solo `request.auth.uid`).
     - *Contador de respuestas:* Solo puede incrementar `respuestas_count` en exactamente `+1` (`request.resource.data.respuestas_count == resource.data.respuestas_count + 1`).
     - *Moderador/Admin:* Identificado por Custom Claim `request.auth.token.role in ['admin', 'moderator']` puede ocultar/moderar (`estado`).
   - **Eliminación (`delete`):** Autor original o moderador/admin.
   - **Respuestas (`replies/{replyId}`):** `autor_uid == request.auth.uid`, `contenido` string 1–2000 chars.
   - **Reportes de moderación (`forum_reports/{reportId}`):** Cualquier usuario autenticado puede crear un reporte con `reporter_uid == request.auth.uid`; solo moderadores/admins pueden leer o resolver reportes.
3. **Configuración administrativa (`config/{docId}`):**
   - Lectura permitida a clientes (`sostenimiento`); escritura exclusiva de `admin` / backend (`false` desde cliente).

---

## 3. Hardening Adicional Recomendado para Despliegue Futuro

- **Firebase App Check:** Activar reCAPTCHA Enterprise (Web) y Play Integrity / App Attest (Android/iOS) para mitigar abuso automatizado y bots en el foro.
- **Restricción de API Key en Google Cloud:** Limitar la clave de `firebase_options.dart` por referentes HTTP (`https://verbum-v1.vercel.app/*`) y APIs específicas.
- **Rate Limiting en Backend:** Cuando se habiliten Cloud Functions, reforzar límites de publicación (ej. máx. 5 temas/hora y 20 respuestas/hora por `uid`) complementando el cooldown local del cliente.

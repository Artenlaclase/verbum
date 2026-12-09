# AGENTS.md — Verbum 2.0

## Identidad y Propósito

**VERBUM** es una **plataforma bíblica cristiana de carácter ecuménico**, abierta a personas y comunidades de todas las tradiciones cristianas.

**Lema:**
> **LA PALABRA PERMANECE. LA COMUNIDAD LA SOSTIENE.**

No está centrada exclusivamente en el catolicismo ni en ninguna denominación particular. Su propósito es facilitar la lectura, el estudio, la reflexión personal y el encuentro comunitario en torno a las Sagradas Escrituras.

---

## Los Cinco Pilares de Verbum

1. **LECTURA:** Acceso libre, claro y multiplataforma a las Sagradas Escrituras (edición inicial: Reina-Valera 1909 de dominio público; evolución planificada a motor multiversión respetando licencias, cánones y sistemas de versificación).
2. **ESTUDIO:** Herramientas de comprensión bíblica, búsqueda completa en los 66 libros, notas personales y futuras referencias cruzadas y comparación de traducciones.
3. **REFLEXIÓN:** Lectura diaria, guía temática, futura *Palabra del Día* y planes de lectura (anual, Evangelios, Salmos).
4. **RELICARIO:** Espacio personal del lector con pasajes guardados, notas, subrayados, marcador continuo y sincronización offline-first multidispositivo.
5. **COMUNIDAD:** Foro fraterno y diálogo respetuoso entre distintas tradiciones cristianas.

> **Calendario Litúrgico:** Recurso complementario y opcional dentro de Verbum (no eje central). Nunca inventar citas bíblicas ni presentar lecturas aproximadas como oficiales.

---

## Modelo de Sostenibilidad (Principios Inmutables)

- **CAMINO ABIERTO:** Acceso gratuito permanente a las funciones espirituales esenciales (Biblia completa, Guía bíblica diaria, búsqueda, lectura offline, comunidad y contenido compartido; cuotas actuales: 5 pasajes y 10 anotaciones).
- **CUSTODIO DE LA PALABRA:** Colaboración económica opcional para sostener el desarrollo, mantenimiento y administración de Verbum (Relicario sin las cuotas de 5 pasajes y 10 anotaciones). Nunca convierte el aporte económico en un privilegio espiritual.
- **COMUNIDAD VERBUM (Documentación futura — desactivada en Etapa 3A):** Sostenimiento institucional abierto a iglesias cristianas, congregaciones, comunidades religiosas, colegios y organizaciones. Permanece oculta y desactivada en la interfaz mientras no sea autorizada su activación.

### Política de Colaboración No Invasiva

1. **Sin lenguaje comercial ni presión:** Prohibida la publicidad, ventanas emergentes intrusivas, tácticas de conversión, urgencia artificial o solicitudes insistentes de aportes.
2. **Lenguaje sobrio:** Usar expresiones como *«Colaborar con Verbum»*, *«Mi colaboración»* y *«Custodio de la Palabra»*, acompañadas del lema *«La Palabra permanece. La comunidad la sostiene»*.
3. **Ubicación discreta:** Presentar la colaboración únicamente desde **Perfil** y **Acerca de Verbum**, sin interrumpir jamás la lectura ni la oración.
4. **Conservación íntegra de datos:** Al finalizar un aporte, todos los datos personales existentes (pasajes, notas y subrayados) se conservan íntegramente; nunca se eliminan ni se bloquea su lectura, edición o exportación.
5. **Integración de pagos solo por backend:** Toda pasarela futura (arquitectura preparada para Flow.cl) escribe permisos exclusivamente desde backend/Admin SDK en `users/{uid}/entitlements/current`.

---

## Reglas Técnicas para Agentes y Desarrolladores

1. **Autoridad de permisos:** El estado de Custodio/Comunidad solo puede leerse desde `users/{uid}/entitlements/current` (solo lectura para cliente; escritura exclusiva por backend/Admin SDK) bajo política *fail-closed*. Jamás confiar en preferencias editables ni backups JSON.
2. **Seguridad Firebase:** No desplegar reglas ni tocar el proyecto de producción `verbumv1` sin autorización expresa. Usar `demo-verbum` para pruebas locales.
3. **Integridad offline-first:** Toda escritura de estudio personal usa identificadores únicos (`remote_id`), aislamiento por `uid`, cola persistente (`SyncQueueService`) con preservación de errores (*dead-letter*) y tombstones remotos para eliminación multidispositivo.
4. **Documentación local:** Todos los informes de auditoría y `REGISTRO_CAMBIOS.md` dentro de `docs/audit/` permanecen en `.gitignore`.
5. **Licencias bíblicas:** No incorporar nuevas traducciones de la Biblia sin verificación explícita de licencia o dominio público.
6. **Pruebas y veracidad:** No declarar pruebas como exitosas sin ejecutarlas realmente; no ocultar errores ni debilitar expectativas de prueba.

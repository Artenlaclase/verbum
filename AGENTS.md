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

- **CAMINO ABIERTO:** Acceso gratuito permanente a las funciones espirituales esenciales.
- **CUSTODIO DE LA PALABRA:** Colaboración económica voluntaria para sostener infraestructura y desarrollo y acceder a herramientas avanzadas de estudio. Nunca convierte el aporte económico en un privilegio espiritual.
- **COMUNIDAD VERBUM:** Sostenimiento institucional abierto a iglesias cristianas, congregaciones, comunidades religiosas, colegios y organizaciones.

---

## Reglas Técnicas para Agentes y Desarrolladores

1. **Autoridad de permisos:** El estado de Custodio/Comunidad solo puede leerse desde `users/{uid}/entitlements/current` (solo lectura para cliente; escritura exclusiva por backend/Admin SDK) bajo política *fail-closed*. Jamás confiar en preferencias editables ni backups JSON.
2. **Seguridad Firebase:** No desplegar reglas ni tocar el proyecto de producción `verbumv1` sin autorización expresa. Usar `demo-verbum` para pruebas locales.
3. **Integridad offline-first:** Toda escritura de estudio personal usa identificadores únicos (`remote_id`), aislamiento por `uid`, cola persistente (`SyncQueueService`) con preservación de errores (*dead-letter*) y tombstones remotos para eliminación multidispositivo.
4. **Documentación local:** Todos los informes de auditoría y `REGISTRO_CAMBIOS.md` dentro de `docs/audit/` permanecen en `.gitignore`.
5. **Licencias bíblicas:** No incorporar nuevas traducciones de la Biblia sin verificación explícita de licencia o dominio público.
6. **Pruebas y veracidad:** No declarar pruebas como exitosas sin ejecutarlas realmente; no ocultar errores ni debilitar expectativas de prueba.

/// Versiones vigentes de los documentos legales de Verbum 2.0 (Etapa 6.2).
/// Marco referencial: Legislación de Chile — Ley N.° 19.628, Ley N.° 21.719 y Ley N.° 19.496.
class LegalDocumentVersions {
  LegalDocumentVersions._();

  static const String currentVersion = '2026.1';
}

enum LegalDocumentType {
  terms('Términos y condiciones'),
  privacy('Política de privacidad'),
  communications('Política de comunicaciones'),
  communityRules('Normas de la comunidad'),
  collaborationTerms('Condiciones de colaboración');

  final String title;
  const LegalDocumentType(this.title);
}

class LegalDocumentContent {
  final LegalDocumentType type;
  final String version;
  final String subtitle;
  final List<({String heading, String body})> sections;

  const LegalDocumentContent({
    required this.type,
    required this.version,
    required this.subtitle,
    required this.sections,
  });
}

/// Borradores legales públicos conforme al marco jurídico chileno
/// (Ley 19.628, Ley 21.719 sobre Protección de Datos Personales y Ley 19.496
/// sobre Protección de los Derechos de los Consumidores).
///
/// Todos los datos del responsable y requisitos sujetos a validación jurídica
/// aparecen explícitamente marcados como `[PENDIENTE DE REVISIÓN LEGAL]`.
class LegalDocumentsCatalog {
  LegalDocumentsCatalog._();

  static const String _controllerPlaceholder =
      '[PENDIENTE DE REVISIÓN LEGAL: Indicar Nombre o Razón Social del Responsable, '
      'RUT, domicilio legal en Chile y correo oficial de contacto / Delegado de Protección de Datos.]';

  static LegalDocumentContent get(LegalDocumentType type) => switch (type) {
        LegalDocumentType.terms => const LegalDocumentContent(
            type: LegalDocumentType.terms,
            version: LegalDocumentVersions.currentVersion,
            subtitle: 'Borrador legal · Marco jurídico de Chile (Ley 19.496)',
            sections: [
              (
                heading: '1. Identidad y objeto de la plataforma',
                body:
                    'Verbum 2.0 es una plataforma bíblica cristiana de carácter ecuménico, '
                    'abierta a personas y comunidades de todas las tradiciones cristianas. '
                    'La lectura de la Biblia (Reina-Valera 1909 de dominio público), la Guía '
                    'bíblica diaria, la búsqueda y el acceso offline son gratuitos de forma permanente.\n\n'
                    '$_controllerPlaceholder',
              ),
              (
                heading: '2. Registro y cuentas',
                body:
                    'El uso de lectura básica no exige registro. Para sincronizar tu Relicario '
                    'entre dispositivos o participar en la comunidad, puedes crear una cuenta '
                    'aceptando expresamente estos Términos y declarando la lectura de la Política de privacidad.',
              ),
              (
                heading: '3. Propiedad intelectual y textos bíblicos',
                body:
                    'La edición Reina-Valera 1909 es de dominio público. Tus notas personales, '
                    'pasajes guardados y reflexiones te pertenecen íntegramente.',
              ),
              (
                heading: '4. Jurisdicción y vigencia',
                body:
                    'Estos términos se rigen por las leyes de la República de Chile. '
                    '[PENDIENTE DE REVISIÓN LEGAL: Confirmar tribunal competente y cláusula de modificaciones.]',
              ),
            ],
          ),
        LegalDocumentType.privacy => const LegalDocumentContent(
            type: LegalDocumentType.privacy,
            version: LegalDocumentVersions.currentVersion,
            subtitle: 'Borrador legal · Ley N.° 19.628 y Ley N.° 21.719 (Chile)',
            sections: [
              (
                heading: '1. Responsable del tratamiento',
                body: _controllerPlaceholder,
              ),
              (
                heading: '2. Protección reforzada de datos sensibles (creencias religiosas)',
                body:
                    'Conforme a la Ley N.° 19.628 y la Ley N.° 21.719, las notas personales, '
                    'subrayados, pasajes guardados y cualquier contenido que pueda revelar '
                    'creencias o convicciones religiosas constituyen DATOS SENSIBLES.\n\n'
                    'Verbum aplica aislamiento estricto por usuario (UID): ni administradores ni '
                    'moderadores tienen acceso a tus notas, subrayados ni pasajes privados, y estos '
                    'datos JAMÁS se utilizan para perfilamiento, publicidad ni segmentación de comunicaciones.',
              ),
              (
                heading: '3. Finalidad y base de licitud',
                body:
                    'Tratamos únicamente tu correo y credenciales de autenticación para proveer '
                    'sincronización multidispositivo, seguridad de la cuenta y, si así lo eliges '
                    'de forma independiente, el envío del Boletín de la comunidad.',
              ),
              (
                heading: '4. Derechos ARCO+ (acceso, rectificación, cancelación, oposición y portabilidad)',
                body:
                    'Puedes exportar tus datos en formato JSON y solicitar la eliminación de tu '
                    'cuenta directamente desde Perfil → Mis comunicaciones y privacidad.\n\n'
                    '[PENDIENTE DE REVISIÓN LEGAL: Definir plazos legales exactos de retención y borrado definitivo.]',
              ),
            ],
          ),
        LegalDocumentType.communications => const LegalDocumentContent(
            type: LegalDocumentType.communications,
            version: LegalDocumentVersions.currentVersion,
            subtitle: 'Separación estricta entre boletín voluntario y avisos esenciales',
            sections: [
              (
                heading: '1. Boletín de la comunidad (voluntario / opt-in)',
                body:
                    'El Boletín de la comunidad es completamente opcional y se encuentra '
                    'desmarcado por defecto. Nunca suscribimos automáticamente a cuentas '
                    'nuevas ni a cuentas existentes. No utilizamos notas, subrayados ni '
                    'preferencias espirituales para segmentar envíos.',
              ),
              (
                heading: '2. Baja inmediata sin iniciar sesión',
                body:
                    'Cada boletín incluye un enlace firmado de desuscripción en un clic que '
                    'funciona sin iniciar sesión y surte efecto inmediato en todos los envíos posteriores. '
                    'También puedes activar o desactivar el boletín en Perfil → Mis comunicaciones.',
              ),
              (
                heading: '3. Comunicaciones esenciales de seguridad y colaboración',
                body:
                    'Los avisos esenciales (verificación de correo, recuperación de contraseña, '
                    'confirmación de aportes, avisos de vencimiento a 5 y 1 día, o cancelación) '
                    'son independientes del boletín voluntario y no contienen publicidad ni promociones.',
              ),
            ],
          ),
        LegalDocumentType.communityRules => const LegalDocumentContent(
            type: LegalDocumentType.communityRules,
            version: LegalDocumentVersions.currentVersion,
            subtitle: 'Convivencia fraterna y respeto ecuménico',
            sections: [
              (
                heading: '1. Espíritu ecuménico',
                body:
                    'Verbum acoge a personas de todas las tradiciones cristianas. Se espera '
                    'trato respetuoso, escucha fraterna y diálogo constructivo en torno a las Escrituras.',
              ),
              (
                heading: '2. Conductas no permitidas',
                body:
                    'No se permiten insultos, acoso, proselitismo agresivo, spam, enlaces '
                    'comerciales no autorizados ni publicación de datos personales de terceros.',
              ),
              (
                heading: '3. Moderación y reportes',
                body:
                    'Cualquier miembro puede reportar contenido inapropiado. Los moderadores y '
                    'administradores actúan con trazabilidad registrada en auditoría inmutable.',
              ),
            ],
          ),
        LegalDocumentType.collaborationTerms => const LegalDocumentContent(
            type: LegalDocumentType.collaborationTerms,
            version: LegalDocumentVersions.currentVersion,
            subtitle: 'Borrador legal · Modelo «Un Café» y Ley N.° 19.496 (SERNAC)',
            sections: [
              (
                heading: '1. Colaboración opcional «Un Café»',
                body:
                    '«Custodio de la Palabra» es una colaboración económica voluntaria desde '
                    '\$2.990 CLP (1, 2, 3 cafés o importe personalizado) para sostener el '
                    'desarrollo y mantenimiento de Verbum. Nunca otorga privilegios espirituales '
                    'y todos los Custodios reciben idénticos beneficios (Relicario ampliado: 50 pasajes '
                    'y 100 anotaciones combinadas).',
              ),
              (
                heading: '2. Modalidad única por defecto y mensual con consentimiento',
                body:
                    'Por defecto, el aporte es único por 30 días sin renovación automática. '
                    'La modalidad mensual solo se activa con consentimiento explícito y puede '
                    'cancelarse en cualquier momento sin penalizaciones desde Perfil → Mi colaboración.',
              ),
              (
                heading: '3. Conservación y archivado no destructivo',
                body:
                    'Al vencer una colaboración, los registros excedentes se archivan sin eliminarse '
                    'jamás (conservando activos por defecto los más recientes) y siempre pueden '
                    'consultarse, editarse, exportarse o recuperarse dentro de la cuota vigente.',
              ),
              (
                heading: '4. Aspectos tributarios pendientes',
                body:
                    '[PENDIENTE DE REVISIÓN LEGAL Y TRIBUTARIA: Inicio de actividades ante SII, '
                    'emisión de boleta/factura electrónica (DTE), tratamiento de IVA y habilitación '
                    'oficial de Flow.cl en producción.]',
              ),
            ],
          ),
      };
}

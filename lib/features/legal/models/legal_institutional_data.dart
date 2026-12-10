/// Datos institucionales y legales centralizados que debe completar el titular
/// antes de autorizar la publicación de Verbum 2.0 (Etapa 7C).
///
/// ÚNICO ARCHIVO A EDITAR PARA COMPLETAR LOS TEXTOS LEGALES DEL TITULAR.
/// Todos los 5 documentos públicos (`legal_documents.dart`) leen desde aquí.
class LegalInstitutionalData {
  LegalInstitutionalData._();

  // ==================== ESCENARIO A (OBLIGATORIO PARA LANZAMIENTO GRATUITO) ====================

  /// 1. Nombre completo de la persona natural o Razón Social de la entidad responsable.
  static const String controllerName =
      '[PENDIENTE DE REVISIÓN LEGAL: Nombre o Razón Social del Responsable]';

  /// 2. RUT del responsable en Chile (ej. 12.345.678-9 o 76.123.456-K).
  static const String controllerRut =
      '[PENDIENTE DE REVISIÓN LEGAL: RUT en Chile]';

  /// 3. Domicilio legal en Chile (comuna y ciudad).
  static const String legalAddress =
      '[PENDIENTE DE REVISIÓN LEGAL: Domicilio legal en Chile]';

  /// 4. Correo oficial de contacto y Delegado de Protección de Datos (DPO).
  static const String contactAndDpoEmail =
      '[PENDIENTE DE REVISIÓN LEGAL: Correo oficial de contacto / Delegado de Protección de Datos]';

  /// 5. Tribunal competente y cláusula de modificaciones (Términos y condiciones).
  static const String jurisdictionAndModificationsClause =
      '[PENDIENTE DE REVISIÓN LEGAL: Confirmar tribunal competente y cláusula de modificaciones.]';

  /// 6. Plazos exactos de retención y borrado definitivo (Política de privacidad, Ley 21.719).
  static const String retentionAndDeletionClause =
      '[PENDIENTE DE REVISIÓN LEGAL: Definir plazos legales exactos de retención y borrado definitivo.]';

  // ==================== ESCENARIO B (SOLO AL ACTIVAR PAGOS FLOW.CL) ====================

  /// 7. Cláusula tributaria y SII (boleta/factura electrónica DTE, IVA y Flow.cl Producción).
  static const String taxAndSiiClause =
      '[PENDIENTE DE REVISIÓN LEGAL Y TRIBUTARIA: Inicio de actividades ante SII, '
      'emisión de boleta/factura electrónica (DTE), tratamiento de IVA y habilitación '
      'oficial de Flow.cl en producción.]';

  /// Bloque consolidado del Responsable del Tratamiento mostrado en Términos y Privacidad.
  static String get controllerDisclosureBlock =>
      'Responsable: $controllerName · RUT: $controllerRut · '
      'Domicilio legal: $legalAddress · Contacto / DPO: $contactAndDpoEmail.';

  /// Devuelve la lista de campos de Escenario A que aún contienen marcadores pendientes.
  static List<String> get pendingEscenarioAFields {
    const entries = <String, String>{
      'controllerName': controllerName,
      'controllerRut': controllerRut,
      'legalAddress': legalAddress,
      'contactAndDpoEmail': contactAndDpoEmail,
      'jurisdictionAndModificationsClause': jurisdictionAndModificationsClause,
      'retentionAndDeletionClause': retentionAndDeletionClause,
    };
    return entries.entries
        .where((e) => e.value.contains('[PENDIENTE'))
        .map((e) => e.key)
        .toList(growable: false);
  }

  /// `true` cuando todos los datos del titular requeridos para Escenario A están completos.
  static bool get isReadyForEscenarioALaunch => pendingEscenarioAFields.isEmpty;
}

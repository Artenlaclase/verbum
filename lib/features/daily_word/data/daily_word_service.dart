import 'dart:math';

import '../../bible/data/bible_repository.dart';
import '../../bible/models/bible_verse.dart';
import '../models/daily_word.dart';

/// Servicio offline de «Guía bíblica para tu día» (120 pasajes del corpus RVR09).
///
/// - 24 pasajes × 5 temáticas ecuménicas = 120 pasajes reales del corpus local.
/// - Sin textos inventados y sin promesas de curación física automática ni
///   prosperidad económica.
/// - Pasaje diario estable por fecha local (`YYYY-MM-DD`), selección por tema y «Al azar».
class DailyWordService {
  final BibleRepository _bibleRepository;

  DailyWordService({BibleRepository? bibleRepository})
      : _bibleRepository = bibleRepository ?? BibleRepository();

  static const List<DailyWordEntry> catalog = <DailyWordEntry>[
    // ==================== 1. AMOR (24 pasajes) ====================
    DailyWordEntry(
      id: 'amo_01_1co_13_4_7',
      libroId: 46, libroNombre: '1 Corintios', abreviatura: '1 Co',
      capitulo: 13, versiculoInicio: 4, versiculoFin: 7,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'El amor paciente y benigno sostiene los vínculos cotidianos.',
    ),
    DailyWordEntry(
      id: 'amo_02_1co_13_13',
      libroId: 46, libroNombre: '1 Corintios', abreviatura: '1 Co',
      capitulo: 13, versiculoInicio: 13, versiculoFin: 13,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Que la caridad sea el centro de tus palabras y gestos hoy.',
    ),
    DailyWordEntry(
      id: 'amo_03_1co_16_14',
      libroId: 46, libroNombre: '1 Corintios', abreviatura: '1 Co',
      capitulo: 16, versiculoInicio: 14, versiculoFin: 14,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Lleva el amor a lo más sencillo de tu jornada.',
    ),
    DailyWordEntry(
      id: 'amo_04_1jn_4_7_8',
      libroId: 62, libroNombre: '1 Juan', abreviatura: '1 Jn',
      capitulo: 4, versiculoInicio: 7, versiculoFin: 8,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Amar con sinceridad refleja la presencia de Dios.',
    ),
    DailyWordEntry(
      id: 'amo_05_1jn_4_11_12',
      libroId: 62, libroNombre: '1 Juan', abreviatura: '1 Jn',
      capitulo: 4, versiculoInicio: 11, versiculoFin: 12,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'El amor mutuo hace visible la gracia en comunidad.',
    ),
    DailyWordEntry(
      id: 'amo_06_1jn_4_18',
      libroId: 62, libroNombre: '1 Juan', abreviatura: '1 Jn',
      capitulo: 4, versiculoInicio: 18, versiculoFin: 18,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'El amor sereno disipa el temor y abre el corazón.',
    ),
    DailyWordEntry(
      id: 'amo_07_1jn_4_19',
      libroId: 62, libroNombre: '1 Juan', abreviatura: '1 Jn',
      capitulo: 4, versiculoInicio: 19, versiculoFin: 19,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Antes de dar, reconoce que ya eres amado.',
    ),
    DailyWordEntry(
      id: 'amo_08_1jn_3_18',
      libroId: 62, libroNombre: '1 Juan', abreviatura: '1 Jn',
      capitulo: 3, versiculoInicio: 18, versiculoFin: 18,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Transforma el afecto en acciones concretas y verdaderas.',
    ),
    DailyWordEntry(
      id: 'amo_09_jn_13_34_35',
      libroId: 43, libroNombre: 'Juan', abreviatura: 'Jn',
      capitulo: 13, versiculoInicio: 34, versiculoFin: 35,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'El amor fraterno es la señal más clara del Evangelio.',
    ),
    DailyWordEntry(
      id: 'amo_10_jn_15_12_13',
      libroId: 43, libroNombre: 'Juan', abreviatura: 'Jn',
      capitulo: 15, versiculoInicio: 12, versiculoFin: 13,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Entregar tiempo y escucha es una forma cotidiana de amar.',
    ),
    DailyWordEntry(
      id: 'amo_11_jn_3_16',
      libroId: 43, libroNombre: 'Juan', abreviatura: 'Jn',
      capitulo: 3, versiculoInicio: 16, versiculoFin: 16,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Contempla la amplitud del amor de Dios por el mundo.',
    ),
    DailyWordEntry(
      id: 'amo_12_rom_8_38_39',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 8, versiculoInicio: 38, versiculoFin: 39,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Ninguna circunstancia puede separarte del amor de Dios.',
    ),
    DailyWordEntry(
      id: 'amo_13_rom_12_9_10',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 12, versiculoInicio: 9, versiculoFin: 10,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Cultiva un cariño sin fingimiento y honra a los demás.',
    ),
    DailyWordEntry(
      id: 'amo_14_rom_13_10',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 13, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Cuidar al prójimo es el cumplimiento vivo de la ley.',
    ),
    DailyWordEntry(
      id: 'amo_15_col_3_14',
      libroId: 51, libroNombre: 'Colosenses', abreviatura: 'Col',
      capitulo: 3, versiculoInicio: 14, versiculoFin: 14,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'La caridad enlaza todas las virtudes en unidad.',
    ),
    DailyWordEntry(
      id: 'amo_16_ef_4_2',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 4, versiculoInicio: 2, versiculoFin: 2,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Sostén con humildad y mansedumbre a quienes caminan contigo.',
    ),
    DailyWordEntry(
      id: 'amo_17_ef_5_2',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 5, versiculoInicio: 2, versiculoFin: 2,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Camina en amor con gratitud y entrega serena.',
    ),
    DailyWordEntry(
      id: 'amo_18_gal_5_13_14',
      libroId: 48, libroNombre: 'Gálatas', abreviatura: 'Gá',
      capitulo: 5, versiculoInicio: 13, versiculoFin: 14,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'La verdadera libertad se expresa sirviendo por amor.',
    ),
    DailyWordEntry(
      id: 'amo_19_1pe_4_8',
      libroId: 60, libroNombre: '1 Pedro', abreviatura: '1 P',
      capitulo: 4, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'El amor ferviente abre espacio para el perdón.',
    ),
    DailyWordEntry(
      id: 'amo_20_prv_10_12',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 10, versiculoInicio: 12, versiculoFin: 12,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Elige la compasión sobre el rencor en cada conversación.',
    ),
    DailyWordEntry(
      id: 'amo_21_prv_3_3',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 3, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Guarda la misericordia y la verdad cerca del corazón.',
    ),
    DailyWordEntry(
      id: 'amo_22_sal_86_15',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 86, versiculoInicio: 15, versiculoFin: 15,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Confía en la paciencia y misericordia constante del Señor.',
    ),
    DailyWordEntry(
      id: 'amo_23_sal_136_1',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 136, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Su misericordia permanece fiel hoy y siempre.',
    ),
    DailyWordEntry(
      id: 'amo_24_jer_31_3',
      libroId: 24, libroNombre: 'Jeremías', abreviatura: 'Jer',
      capitulo: 31, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.amor,
      reflectionPrompt: 'Descansa en un amor eterno que te acompaña con misericordia.',
    ),

    // ==================== 2. DINERO Y TRABAJO (24 pasajes) ====================
    // Enfoque: diligencia, honradez, contentamiento, generosidad y buena administración (sin evangelio de la prosperidad).
    DailyWordEntry(
      id: 'din_01_col_3_23_24',
      libroId: 51, libroNombre: 'Colosenses', abreviatura: 'Col',
      capitulo: 3, versiculoInicio: 23, versiculoFin: 24,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Ofrece tu labor diaria con integridad y buen ánimo.',
    ),
    DailyWordEntry(
      id: 'din_02_prv_16_3',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 16, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Encomienda tus proyectos y decisiones con prudencia.',
    ),
    DailyWordEntry(
      id: 'din_03_prv_14_23',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 14, versiculoInicio: 23, versiculoFin: 23,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'La constancia silenciosa rinde fruto más que las promesas vacías.',
    ),
    DailyWordEntry(
      id: 'din_04_prv_12_11',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 12, versiculoInicio: 11, versiculoFin: 11,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Dedica tu energía a lo útil y evita distracciones vanas.',
    ),
    DailyWordEntry(
      id: 'din_05_prv_21_5',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 21, versiculoInicio: 5, versiculoFin: 5,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Planifica con calma; la precipitación suele nublar el juicio.',
    ),
    DailyWordEntry(
      id: 'din_06_prv_11_1',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 11, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'La honradez en cada trato dignifica tu trabajo.',
    ),
    DailyWordEntry(
      id: 'din_07_prv_11_25',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 11, versiculoInicio: 25, versiculoFin: 25,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Compartir con generosidad ensancha el corazón.',
    ),
    DailyWordEntry(
      id: 'din_08_prv_15_16',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 15, versiculoInicio: 16, versiculoFin: 16,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Vale más la sencillez con paz que la abundancia con angustia.',
    ),
    DailyWordEntry(
      id: 'din_09_prv_16_8',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 16, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'La rectitud tiene mayor valor que cualquier ganancia injusta.',
    ),
    DailyWordEntry(
      id: 'din_10_prv_22_1',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 22, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Cuida tu buen nombre y coherencia por encima de lo material.',
    ),
    DailyWordEntry(
      id: 'din_11_prv_22_29',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 22, versiculoInicio: 29, versiculoFin: 29,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'El esmero en tu oficio es una forma noble de servicio.',
    ),
    DailyWordEntry(
      id: 'din_12_ecl_3_12_13',
      libroId: 21, libroNombre: 'Eclesiastés', abreviatura: 'Ec',
      capitulo: 3, versiculoInicio: 12, versiculoFin: 13,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Agradece el pan cotidiano y disfruta con sencillez el fruto de tu labor.',
    ),
    DailyWordEntry(
      id: 'din_13_ecl_5_10',
      libroId: 21, libroNombre: 'Eclesiastés', abreviatura: 'Ec',
      capitulo: 5, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'La plenitud no nace de acumular, sino de vivir con propósito.',
    ),
    DailyWordEntry(
      id: 'din_14_ecl_9_10',
      libroId: 21, libroNombre: 'Eclesiastés', abreviatura: 'Ec',
      capitulo: 9, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Pon atención y cuidado en la tarea que tienes entre manos hoy.',
    ),
    DailyWordEntry(
      id: 'din_15_mt_6_24',
      libroId: 40, libroNombre: 'Mateo', abreviatura: 'Mt',
      capitulo: 6, versiculoInicio: 24, versiculoFin: 24,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Mantén los bienes al servicio de la vida, nunca como dueños del corazón.',
    ),
    DailyWordEntry(
      id: 'din_16_mt_6_33',
      libroId: 40, libroNombre: 'Mateo', abreviatura: 'Mt',
      capitulo: 6, versiculoInicio: 33, versiculoFin: 33,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Ordena tus prioridades buscando primero la justicia y el bien.',
    ),
    DailyWordEntry(
      id: 'din_17_lc_12_15',
      libroId: 42, libroNombre: 'Lucas', abreviatura: 'Lc',
      capitulo: 12, versiculoInicio: 15, versiculoFin: 15,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Tu dignidad no se mide por lo que posees.',
    ),
    DailyWordEntry(
      id: 'din_18_lc_16_10',
      libroId: 42, libroNombre: 'Lucas', abreviatura: 'Lc',
      capitulo: 16, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'La fidelidad comienza en las responsabilidades pequeñas.',
    ),
    DailyWordEntry(
      id: 'din_19_1ti_6_6_8',
      libroId: 54, libroNombre: '1 Timoteo', abreviatura: '1 Ti',
      capitulo: 6, versiculoInicio: 6, versiculoFin: 8,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'El contentamiento sereno es una riqueza que nadie puede quitar.',
    ),
    DailyWordEntry(
      id: 'din_20_1ti_6_17_18',
      libroId: 54, libroNombre: '1 Timoteo', abreviatura: '1 Ti',
      capitulo: 6, versiculoInicio: 17, versiculoFin: 18,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Administra lo que tienes con humildad y disposición a ayudar.',
    ),
    DailyWordEntry(
      id: 'din_21_heb_13_5',
      libroId: 58, libroNombre: 'Hebreos', abreviatura: 'He',
      capitulo: 13, versiculoInicio: 5, versiculoFin: 5,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Vive libre de la codicia, confiando en la compañía de Dios.',
    ),
    DailyWordEntry(
      id: 'din_22_ef_4_28',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 4, versiculoInicio: 28, versiculoFin: 28,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'El trabajo honesto sustenta y permite tender la mano al necesitado.',
    ),
    DailyWordEntry(
      id: 'din_23_2ts_3_10_12',
      libroId: 53, libroNombre: '2 Tesalonicenses', abreviatura: '2 Ts',
      capitulo: 3, versiculoInicio: 10, versiculoFin: 12,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Trabaja con sosiego y responsabilidad junto a tu comunidad.',
    ),
    DailyWordEntry(
      id: 'din_24_sal_90_17',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 90, versiculoInicio: 17, versiculoFin: 17,
      theme: DailyWordTheme.dineroTrabajo,
      reflectionPrompt: 'Pide sabiduría para que la obra de tus manos sea fecunda y justa.',
    ),

    // ==================== 3. SALUD (24 pasajes) ====================
    // Enfoque: consuelo, fortaleza interior, descanso, cuidado del cuerpo y esperanza en la fragilidad (sin prometer curaciones automáticas).
    DailyWordEntry(
      id: 'sal_01_sal_73_26',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 73, versiculoInicio: 26, versiculoFin: 26,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Aun en la debilidad física, Dios es fortaleza del corazón.',
    ),
    DailyWordEntry(
      id: 'sal_02_2co_12_9',
      libroId: 47, libroNombre: '2 Corintios', abreviatura: '2 Co',
      capitulo: 12, versiculoInicio: 9, versiculoFin: 9,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'La gracia acompaña y sostiene también en medio de la fragilidad.',
    ),
    DailyWordEntry(
      id: 'sal_03_2co_4_16',
      libroId: 47, libroNombre: '2 Corintios', abreviatura: '2 Co',
      capitulo: 4, versiculoInicio: 16, versiculoFin: 16,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'El ánimo interior se renueva día tras día con esperanza.',
    ),
    DailyWordEntry(
      id: 'sal_04_mt_11_28_30',
      libroId: 40, libroNombre: 'Mateo', abreviatura: 'Mt',
      capitulo: 11, versiculoInicio: 28, versiculoFin: 30,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Permítete descansar y entregar el peso del cansancio.',
    ),
    DailyWordEntry(
      id: 'sal_05_isa_40_29_31',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 40, versiculoInicio: 29, versiculoFin: 31,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Cuando falten las fuerzas, espera con calma en el Señor.',
    ),
    DailyWordEntry(
      id: 'sal_06_isa_41_10',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 41, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'No enfrentas el dolor ni la incertidumbre en soledad.',
    ),
    DailyWordEntry(
      id: 'sal_07_isa_43_2',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 43, versiculoInicio: 2, versiculoFin: 2,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'La presencia fiel de Dios te acompaña al atravesar pruebas.',
    ),
    DailyWordEntry(
      id: 'sal_08_sal_34_18',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 34, versiculoInicio: 18, versiculoFin: 18,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Cercano está el Señor al corazón cansado o afligido.',
    ),
    DailyWordEntry(
      id: 'sal_09_sal_147_3',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 147, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Confía tus heridas emocionales y físicas al cuidado compasivo de Dios.',
    ),
    DailyWordEntry(
      id: 'sal_10_sal_41_3',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 41, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'En días de convalecencia, recibe sustento y compañía serena.',
    ),
    DailyWordEntry(
      id: 'sal_11_sal_46_1',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 46, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Encuentra amparo y sosiego en medio de la tribulación.',
    ),
    DailyWordEntry(
      id: 'sal_12_sal_55_22',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 55, versiculoInicio: 22, versiculoFin: 22,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Descarga tus preocupaciones para cuidar tu salud interior.',
    ),
    DailyWordEntry(
      id: 'sal_13_sal_62_1_2',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 62, versiculoInicio: 1, versiculoFin: 2,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'El silencio confiado devuelve equilibrio al alma.',
    ),
    DailyWordEntry(
      id: 'sal_14_sal_121_1_2',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 121, versiculoInicio: 1, versiculoFin: 2,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Alza tu mirada buscando socorro, serenidad y guía.',
    ),
    DailyWordEntry(
      id: 'sal_15_sal_127_2',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 127, versiculoInicio: 2, versiculoFin: 2,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Honra el descanso como parte esencial de una vida sana.',
    ),
    DailyWordEntry(
      id: 'sal_16_prv_14_30',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 14, versiculoInicio: 30, versiculoFin: 30,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Un corazón apacible favorece el bienestar integral.',
    ),
    DailyWordEntry(
      id: 'sal_17_prv_17_22',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 17, versiculoInicio: 22, versiculoFin: 22,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'La alegría serena y el buen ánimo fortalecen el espíritu.',
    ),
    DailyWordEntry(
      id: 'sal_18_prv_4_23',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 4, versiculoInicio: 23, versiculoFin: 23,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Cuida tus pensamientos y emociones como fuente de vida.',
    ),
    DailyWordEntry(
      id: 'sal_19_1co_6_19_20',
      libroId: 46, libroNombre: '1 Corintios', abreviatura: '1 Co',
      capitulo: 6, versiculoInicio: 19, versiculoFin: 20,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Trata tu cuerpo con respeto, templanza y cuidado responsable.',
    ),
    DailyWordEntry(
      id: 'sal_20_2co_1_3_4',
      libroId: 47, libroNombre: '2 Corintios', abreviatura: '2 Co',
      capitulo: 1, versiculoInicio: 3, versiculoFin: 4,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'El consuelo recibido nos capacita para acompañar a otros.',
    ),
    DailyWordEntry(
      id: 'sal_21_lam_3_22_23',
      libroId: 25, libroNombre: 'Lamentaciones', abreviatura: 'Lm',
      capitulo: 3, versiculoInicio: 22, versiculoFin: 23,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Cada mañana trae una nueva oportunidad de misericordia y cuidado.',
    ),
    DailyWordEntry(
      id: 'sal_22_1pe_5_7',
      libroId: 60, libroNombre: '1 Pedro', abreviatura: '1 P',
      capitulo: 5, versiculoInicio: 7, versiculoFin: 7,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Suelta la ansiedad confiando en que Dios cuida de ti.',
    ),
    DailyWordEntry(
      id: 'sal_23_mr_6_31',
      libroId: 41, libroNombre: 'Marcos', abreviatura: 'Mr',
      capitulo: 6, versiculoInicio: 31, versiculoFin: 31,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Aparta un momento tranquilo para respirar y descansar un poco.',
    ),
    DailyWordEntry(
      id: 'sal_24_fil_4_13',
      libroId: 50, libroNombre: 'Filipenses', abreviatura: 'Fil',
      capitulo: 4, versiculoInicio: 13, versiculoFin: 13,
      theme: DailyWordTheme.salud,
      reflectionPrompt: 'Recibe fortaleza interior para transitar cada etapa con serenidad.',
    ),

    // ==================== 4. AMISTAD Y ARMONÍA (24 pasajes) ====================
    DailyWordEntry(
      id: 'ami_01_prv_17_17',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 17, versiculoInicio: 17, versiculoFin: 17,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Agradece hoy a las amistades fieles que acompañan en todo tiempo.',
    ),
    DailyWordEntry(
      id: 'ami_02_prv_27_9',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 27, versiculoInicio: 9, versiculoFin: 9,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Un consejo sincero y afectuoso alegra el corazón.',
    ),
    DailyWordEntry(
      id: 'ami_03_prv_27_17',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 27, versiculoInicio: 17, versiculoFin: 17,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Crecemos mejor cuando nos ayudamos mutuamente con respeto.',
    ),
    DailyWordEntry(
      id: 'ami_04_ecl_4_9_10',
      libroId: 21, libroNombre: 'Eclesiastés', abreviatura: 'Ec',
      capitulo: 4, versiculoInicio: 9, versiculoFin: 10,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Caminar acompañados nos levanta cuando tropezamos.',
    ),
    DailyWordEntry(
      id: 'ami_05_sal_133_1',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 133, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'La convivencia fraterna en armonía es un don que se cuida cada día.',
    ),
    DailyWordEntry(
      id: 'ami_06_prv_15_1',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 15, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Una respuesta amable desarma tensiones y construye puentes.',
    ),
    DailyWordEntry(
      id: 'ami_07_prv_16_24',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 16, versiculoInicio: 24, versiculoFin: 24,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Las palabras bondadosas traen alivio y cercanía.',
    ),
    DailyWordEntry(
      id: 'ami_08_ef_4_3',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 4, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Guarda la unidad con paciencia y vínculo de paz.',
    ),
    DailyWordEntry(
      id: 'ami_09_ef_4_29',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 4, versiculoInicio: 29, versiculoFin: 29,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Habla para edificar y aportar gracia a quien te escucha.',
    ),
    DailyWordEntry(
      id: 'ami_10_ef_4_32',
      libroId: 49, libroNombre: 'Efesios', abreviatura: 'Ef',
      capitulo: 4, versiculoInicio: 32, versiculoFin: 32,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'La benignidad y el perdón renuevan cualquier relación.',
    ),
    DailyWordEntry(
      id: 'ami_11_col_3_12_13',
      libroId: 51, libroNombre: 'Colosenses', abreviatura: 'Col',
      capitulo: 3, versiculoInicio: 12, versiculoFin: 13,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Practica la misericordia y la paciencia ante las diferencias.',
    ),
    DailyWordEntry(
      id: 'ami_12_rom_12_16',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 12, versiculoInicio: 16, versiculoFin: 16,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Busca el entendimiento mutuo con sencillez y humildad.',
    ),
    DailyWordEntry(
      id: 'ami_13_rom_12_18',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 12, versiculoInicio: 18, versiculoFin: 18,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Haz cuanto esté de tu parte para vivir en armonía con todos.',
    ),
    DailyWordEntry(
      id: 'ami_14_rom_14_19',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 14, versiculoInicio: 19, versiculoFin: 19,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Prioriza aquello que edifica y fortalece la paz común.',
    ),
    DailyWordEntry(
      id: 'ami_15_rom_15_7',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 15, versiculoInicio: 7, versiculoFin: 7,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Recibe al otro con hospitalidad y sin prejuicios.',
    ),
    DailyWordEntry(
      id: 'ami_16_gal_6_2',
      libroId: 48, libroNombre: 'Gálatas', abreviatura: 'Gá',
      capitulo: 6, versiculoInicio: 2, versiculoFin: 2,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Acompañar las cargas de otros aligera el camino compartido.',
    ),
    DailyWordEntry(
      id: 'ami_17_fil_2_2_3',
      libroId: 50, libroNombre: 'Filipenses', abreviatura: 'Fil',
      capitulo: 2, versiculoInicio: 2, versiculoFin: 3,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'La humildad genuina disuelve rivalidades innecesarias.',
    ),
    DailyWordEntry(
      id: 'ami_18_1ts_5_11',
      libroId: 52, libroNombre: '1 Tesalonicenses', abreviatura: '1 Ts',
      capitulo: 5, versiculoInicio: 11, versiculoFin: 11,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Anima hoy a alguien con una palabra oportuna y sincera.',
    ),
    DailyWordEntry(
      id: 'ami_19_heb_10_24_25',
      libroId: 58, libroNombre: 'Hebreos', abreviatura: 'He',
      capitulo: 10, versiculoInicio: 24, versiculoFin: 25,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'La comunidad nos inspira al amor y a las buenas obras.',
    ),
    DailyWordEntry(
      id: 'ami_20_stg_1_19',
      libroId: 59, libroNombre: 'Santiago', abreviatura: 'Stg',
      capitulo: 1, versiculoInicio: 19, versiculoFin: 19,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Escucha primero con atención antes de responder.',
    ),
    DailyWordEntry(
      id: 'ami_21_stg_3_17_18',
      libroId: 59, libroNombre: 'Santiago', abreviatura: 'Stg',
      capitulo: 3, versiculoInicio: 17, versiculoFin: 18,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'La sabiduría verdadera es pacífica, amable y justa.',
    ),
    DailyWordEntry(
      id: 'ami_22_1pe_3_8',
      libroId: 60, libroNombre: '1 Pedro', abreviatura: '1 P',
      capitulo: 3, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Cultiva compasión, afecto fraterno y trato amigable.',
    ),
    DailyWordEntry(
      id: 'ami_23_miq_6_8',
      libroId: 33, libroNombre: 'Miqueas', abreviatura: 'Mi',
      capitulo: 6, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Obra con justicia, ama la misericordia y camina con humildad.',
    ),
    DailyWordEntry(
      id: 'ami_24_mt_7_12',
      libroId: 40, libroNombre: 'Mateo', abreviatura: 'Mt',
      capitulo: 7, versiculoInicio: 12, versiculoFin: 12,
      theme: DailyWordTheme.amistadArmonia,
      reflectionPrompt: 'Trata a cada persona con la misma bondad que deseas recibir.',
    ),

    // ==================== 5. PAZ (24 pasajes) ====================
    DailyWordEntry(
      id: 'paz_01_jn_14_27',
      libroId: 43, libroNombre: 'Juan', abreviatura: 'Jn',
      capitulo: 14, versiculoInicio: 27, versiculoFin: 27,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Recibe una paz serena que el ruido exterior no puede turbar.',
    ),
    DailyWordEntry(
      id: 'paz_02_jn_16_33',
      libroId: 43, libroNombre: 'Juan', abreviatura: 'Jn',
      capitulo: 16, versiculoInicio: 33, versiculoFin: 33,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'En medio de las dificultades, guarda confianza y paz interior.',
    ),
    DailyWordEntry(
      id: 'paz_03_fil_4_6_7',
      libroId: 50, libroNombre: 'Filipenses', abreviatura: 'Fil',
      capitulo: 4, versiculoInicio: 6, versiculoFin: 7,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Presenta tus inquietudes en oración con acción de gracias.',
    ),
    DailyWordEntry(
      id: 'paz_04_fil_4_8_9',
      libroId: 50, libroNombre: 'Filipenses', abreviatura: 'Fil',
      capitulo: 4, versiculoInicio: 8, versiculoFin: 9,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Alimenta tu mente con lo verdadero, honesto y amable.',
    ),
    DailyWordEntry(
      id: 'paz_05_sal_23_1_3',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 23, versiculoInicio: 1, versiculoFin: 3,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Detente junto a aguas de reposo y deja confortar tu alma.',
    ),
    DailyWordEntry(
      id: 'paz_06_sal_23_4',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 23, versiculoInicio: 4, versiculoFin: 4,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Aun en valles oscuros, la compañía de Dios infunde aliento.',
    ),
    DailyWordEntry(
      id: 'paz_07_sal_4_8',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 4, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Cierra el día en paz confiando tu descanso al Señor.',
    ),
    DailyWordEntry(
      id: 'paz_08_sal_29_11',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 29, versiculoInicio: 11, versiculoFin: 11,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Pide fortaleza y bendición de paz para tu casa y comunidad.',
    ),
    DailyWordEntry(
      id: 'paz_09_sal_34_14',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 34, versiculoInicio: 14, versiculoFin: 14,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Busca activamente la paz y síguela con perseverancia.',
    ),
    DailyWordEntry(
      id: 'paz_10_sal_37_7',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 37, versiculoInicio: 7, versiculoFin: 7,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Guarda silencio ante Dios y espera con paciencia serena.',
    ),
    DailyWordEntry(
      id: 'paz_11_sal_46_10',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 46, versiculoInicio: 10, versiculoFin: 10,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Haz una pausa breve: aquieta el ritmo y reconoce su presencia.',
    ),
    DailyWordEntry(
      id: 'paz_12_sal_85_8',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 85, versiculoInicio: 8, versiculoFin: 8,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Escucha en silencio la palabra de paz que el Señor pronuncia.',
    ),
    DailyWordEntry(
      id: 'paz_13_sal_119_165',
      libroId: 19, libroNombre: 'Salmos', abreviatura: 'Sal',
      capitulo: 119, versiculoInicio: 165, versiculoFin: 165,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Amar la Palabra trae estabilidad y paz profunda.',
    ),
    DailyWordEntry(
      id: 'paz_14_isa_26_3',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 26, versiculoInicio: 3, versiculoFin: 3,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'El pensamiento perseverante en Dios guarda en completa paz.',
    ),
    DailyWordEntry(
      id: 'paz_15_isa_30_15',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 30, versiculoInicio: 15, versiculoFin: 15,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'En la quietud y en la confianza reside tu verdadera fortaleza.',
    ),
    DailyWordEntry(
      id: 'paz_16_isa_32_17',
      libroId: 23, libroNombre: 'Isaías', abreviatura: 'Is',
      capitulo: 32, versiculoInicio: 17, versiculoFin: 17,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'La justicia practicada con rectitud produce reposo y seguridad.',
    ),
    DailyWordEntry(
      id: 'paz_17_mt_5_9',
      libroId: 40, libroNombre: 'Mateo', abreviatura: 'Mt',
      capitulo: 5, versiculoInicio: 9, versiculoFin: 9,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Sé instrumento de reconciliación donde haya discordia.',
    ),
    DailyWordEntry(
      id: 'paz_18_rom_5_1',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 5, versiculoInicio: 1, versiculoFin: 1,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Vive desde la paz que brota de la fe reconciliada.',
    ),
    DailyWordEntry(
      id: 'paz_19_rom_8_6',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 8, versiculoInicio: 6, versiculoFin: 6,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Orienta tu mente hacia el Espíritu, fuente de vida y paz.',
    ),
    DailyWordEntry(
      id: 'paz_20_rom_15_13',
      libroId: 45, libroNombre: 'Romanos', abreviatura: 'Ro',
      capitulo: 15, versiculoInicio: 13, versiculoFin: 13,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Que el Dios de esperanza te llene de gozo y paz en el creer.',
    ),
    DailyWordEntry(
      id: 'paz_21_col_3_15',
      libroId: 51, libroNombre: 'Colosenses', abreviatura: 'Col',
      capitulo: 3, versiculoInicio: 15, versiculoFin: 15,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Deja que la paz gobierne tu corazón con gratitud.',
    ),
    DailyWordEntry(
      id: 'paz_22_2ts_3_16',
      libroId: 53, libroNombre: '2 Tesalonicenses', abreviatura: '2 Ts',
      capitulo: 3, versiculoInicio: 16, versiculoFin: 16,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Pide la paz del Señor en todo tiempo y en toda manera.',
    ),
    DailyWordEntry(
      id: 'paz_23_heb_12_14',
      libroId: 58, libroNombre: 'Hebreos', abreviatura: 'He',
      capitulo: 12, versiculoInicio: 14, versiculoFin: 14,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Procura la paz con todos con corazón íntegro.',
    ),
    DailyWordEntry(
      id: 'paz_24_prv_3_5_6',
      libroId: 20, libroNombre: 'Proverbios', abreviatura: 'Pr',
      capitulo: 3, versiculoInicio: 5, versiculoFin: 6,
      theme: DailyWordTheme.paz,
      reflectionPrompt: 'Confiar tus pasos al Señor despeja la inquietud del camino.',
    ),
  ];

  static String formatDateKey(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Pasaje diario determinista y estable durante toda la fecha [date].
  DailyWordEntry entryForDate(DateTime date) {
    final utcDay = DateTime.utc(date.year, date.month, date.day);
    final days = utcDay.difference(DateTime.utc(2024, 1, 1)).inDays;
    final idx = ((days % catalog.length) + catalog.length) % catalog.length;
    return catalog[idx];
  }

  List<DailyWordEntry> entriesForTheme(DailyWordTheme theme) {
    return catalog.where((e) => e.theme == theme).toList(growable: false);
  }

  /// Selecciona un pasaje «Al azar» (global o dentro de [theme]), evitando repetir [excludeId].
  DailyWordEntry randomEntry({
    DailyWordTheme? theme,
    String? excludeId,
    Random? random,
  }) {
    final pool = theme != null ? entriesForTheme(theme) : catalog;
    if (pool.isEmpty) return catalog.first;
    final candidates = excludeId != null
        ? pool.where((e) => e.id != excludeId).toList(growable: false)
        : pool;
    final effectivePool = candidates.isNotEmpty ? candidates : pool;
    final rng = random ?? Random();
    return effectivePool[rng.nextInt(effectivePool.length)];
  }

  /// Resuelve [entry] contra el corpus bíblico real RVR09 mediante [BibleRepository].
  Future<DailyWordPassage> resolveEntry(
    DailyWordEntry entry, {
    DateTime? date,
    bool isDailyDefault = false,
  }) async {
    final effectiveDate = date ?? DateTime.now();
    final chapterVerses =
        await _bibleRepository.getVerses(entry.libroId, entry.capitulo);
    final selected = chapterVerses
        .where(
          (v) =>
              v.numero >= entry.versiculoInicio &&
              v.numero <= entry.versiculoFin,
        )
        .toList(growable: false);

    final text = _composeText(selected);
    return DailyWordPassage(
      entry: entry,
      verses: selected,
      text: text,
      dateKey: formatDateKey(effectiveDate),
      isDailyDefault: isDailyDefault,
    );
  }

  Future<DailyWordPassage> getDailyPassage({DateTime? date}) {
    final effectiveDate = date ?? DateTime.now();
    return resolveEntry(
      entryForDate(effectiveDate),
      date: effectiveDate,
      isDailyDefault: true,
    );
  }

  Future<DailyWordPassage> getRandomPassage({
    DailyWordTheme? theme,
    String? excludeId,
    Random? random,
    DateTime? date,
  }) {
    final entry = randomEntry(
      theme: theme,
      excludeId: excludeId,
      random: random,
    );
    return resolveEntry(entry, date: date, isDailyDefault: false);
  }

  Future<DailyWordPassage> getPassageForTheme(
    DailyWordTheme theme, {
    DateTime? date,
  }) {
    final effectiveDate = date ?? DateTime.now();
    final pool = entriesForTheme(theme);
    final utcDay = DateTime.utc(
      effectiveDate.year,
      effectiveDate.month,
      effectiveDate.day,
    );
    final days = utcDay.difference(DateTime.utc(2024, 1, 1)).inDays;
    final idx = ((days % pool.length) + pool.length) % pool.length;
    return resolveEntry(pool[idx], date: effectiveDate, isDailyDefault: false);
  }

  String _composeText(List<BibleVerse> verses) {
    if (verses.isEmpty) return '';
    if (verses.length == 1) return verses.first.texto.trim();
    return verses.map((v) => '${v.numero} ${v.texto.trim()}').join(' ');
  }
}

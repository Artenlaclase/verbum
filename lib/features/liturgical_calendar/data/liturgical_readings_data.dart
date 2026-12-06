import '../models/daily_reading.dart';

/// Contrato extensible para conectar un Leccionario Católico Oficial autorizado
/// (por ejemplo, cargado desde un paquete verificado JSON/SQLite o servicio eclesiástico).
abstract class LectionaryProvider {
  /// Retorna las lecturas verificadas para una fecha/celebración dada,
  /// o una lista vacía si no existe entrada autorizada para esa fecha.
  List<DailyReading> getReadings({
    required DateTime date,
    required String season,
    required int week,
    required int weekday,
    required String sundayCycle,
    required String weekdayCycle,
    String? celebrationKey,
  });
}

/// Repositorio de lecturas litúrgicas verificadas del Leccionario Romano General.
///
/// Política estricta de Verbum 2.0:
/// - NUNCA inventar referencias bíblicas ni generar citas algorítmicas aproximadas.
/// - Solo retornar lecturas verificadas del Leccionario Romano.
/// - Para fechas sin entrada verificada en el conjunto embebido, retornar lista vacía
///   hasta que se conecte un [LectionaryProvider] autorizado completo.
class LiturgicalReadingsData {
  LiturgicalReadingsData._();

  static LectionaryProvider? _authorizedProvider;

  /// Permite registrar un proveedor externo de leccionario oficial autorizado.
  static void registerAuthorizedProvider(LectionaryProvider? provider) {
    _authorizedProvider = provider;
  }

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Obtiene lecturas verificadas del proveedor autorizado (si está registrado)
  /// o del catálogo verificado embebido. Nunca inventa citas.
  static List<DailyReading> getVerifiedReadings({
    required DateTime date,
    required String season,
    required int week,
    required int weekday,
    required String sundayCycle,
    required String weekdayCycle,
    String? celebrationKey,
  }) {
    if (_authorizedProvider != null) {
      final external = _authorizedProvider!.getReadings(
        date: date,
        season: season,
        week: week,
        weekday: weekday,
        sundayCycle: sundayCycle,
        weekdayCycle: weekdayCycle,
        celebrationKey: celebrationKey,
      );
      if (external.isNotEmpty) return external;
    }

    final fmtDate = _fmt(date);

    // 1. Solemnidades y celebraciones principales verificadas
    if (celebrationKey != null) {
      final solemnity = _getSolemnityReadings(fmtDate, celebrationKey, sundayCycle);
      if (solemnity.isNotEmpty) return solemnity;
    }

    // 2. Domingos verificados del Tiempo Ordinario (Semanas 28–34, Ciclos A/B/C)
    if (season == 'Tiempo Ordinario' && weekday == DateTime.sunday) {
      return _getVerifiedOrdinarySundayReadings(fmtDate, week, sundayCycle);
    }

    // 3. Ferias verificadas de Semanas 31 y 32 (Ciclo II) del Tiempo Ordinario
    if (season == 'Tiempo Ordinario' &&
        weekday != DateTime.sunday &&
        weekdayCycle == 'II') {
      return _getVerifiedOrdinaryWeekdayReadingsYearII(fmtDate, week, weekday);
    }

    // Sin entrada verificada: retornar lista vacía (nunca inventar referencias)
    return const [];
  }

  static List<DailyReading> _buildFour(
    String fmtDate,
    String cycle,
    List<String> refs,
  ) {
    return [
      DailyReading(fecha: fmtDate, ciclo: cycle, tipo: 'primera', referencia: refs[0]),
      DailyReading(fecha: fmtDate, ciclo: cycle, tipo: 'salmo', referencia: refs[1]),
      DailyReading(fecha: fmtDate, ciclo: cycle, tipo: 'segunda', referencia: refs[2]),
      DailyReading(fecha: fmtDate, ciclo: cycle, tipo: 'evangelio', referencia: refs[3]),
    ];
  }

  static List<DailyReading> _getSolemnityReadings(
    String fmtDate,
    String key,
    String cycle,
  ) {
    switch (key) {
      case 'mary_mother_of_god':
        return _buildFour(fmtDate, cycle, [
          'Núm 6:22-27',
          'Sal 67:2-3, 5, 6, 8',
          'Gál 4:4-7',
          'Lc 2:16-21',
        ]);
      case 'epiphany':
        return _buildFour(fmtDate, cycle, [
          'Isa 60:1-6',
          'Sal 72:1-2, 7-8, 10-13',
          'Ef 3:2-3, 5-6',
          'Mt 2:1-12',
        ]);
      case 'christmas':
        return _buildFour(fmtDate, cycle, [
          'Isa 52:7-10',
          'Sal 98:1-6',
          'Heb 1:1-6',
          'Jn 1:1-18',
        ]);
      case 'ash_wednesday':
        return _buildFour(fmtDate, cycle, [
          'Joel 2:12-18',
          'Sal 51:3-6, 12-14, 17',
          '2 Cor 5:20-6:2',
          'Mt 6:1-6, 16-18',
        ]);
      case 'palm_sunday':
        final passionGospel = switch (cycle) {
          'A' => 'Mt 26:14-27:66',
          'B' => 'Mc 14:1-15:47',
          _ => 'Lc 22:14-23:56',
        };
        return _buildFour(fmtDate, cycle, [
          'Isa 50:4-7',
          'Sal 22:8-9, 17-20, 23-24',
          'Fil 2:6-11',
          passionGospel,
        ]);
      case 'holy_thursday':
        return _buildFour(fmtDate, cycle, [
          'Éx 12:1-8, 11-14',
          'Sal 116:12-13, 15-18',
          '1 Cor 11:23-26',
          'Jn 13:1-15',
        ]);
      case 'good_friday':
        return _buildFour(fmtDate, cycle, [
          'Isa 52:13-53:12',
          'Sal 31:2, 6, 12-17, 25',
          'Heb 4:14-16; 5:7-9',
          'Jn 18:1-19:42',
        ]);
      case 'easter_sunday':
        return _buildFour(fmtDate, cycle, [
          'Hch 10:34, 37-43',
          'Sal 118:1-2, 16-17, 22-23',
          'Col 3:1-4',
          'Jn 20:1-9',
        ]);
      case 'ascension':
        final ascensionGospel = switch (cycle) {
          'A' => 'Mt 28:16-20',
          'B' => 'Mc 16:15-20',
          _ => 'Lc 24:46-53',
        };
        return _buildFour(fmtDate, cycle, [
          'Hch 1:1-11',
          'Sal 47:2-3, 6-9',
          'Ef 1:17-23',
          ascensionGospel,
        ]);
      case 'pentecost':
        return _buildFour(fmtDate, cycle, [
          'Hch 2:1-11',
          'Sal 104:1, 24, 29-31, 34',
          '1 Cor 12:3-7, 12-13',
          'Jn 20:19-23',
        ]);
      case 'most_holy_trinity':
        final trinityRefs = switch (cycle) {
          'A' => ['Éx 34:4-6, 8-9', 'Dan 3:52-56', '2 Cor 13:11-13', 'Jn 3:16-18'],
          'B' => ['Dt 4:32-34, 39-40', 'Sal 33:4-6, 9, 18-20, 22', 'Rom 8:14-17', 'Mt 28:16-20'],
          _ => ['Prov 8:22-31', 'Sal 8:4-9', 'Rom 5:1-5', 'Jn 16:12-15'],
        };
        return _buildFour(fmtDate, cycle, trinityRefs);
      case 'corpus_christi':
        final corpusRefs = switch (cycle) {
          'A' => ['Dt 8:2-3, 14-16', 'Sal 147:12-15, 19-20', '1 Cor 10:16-17', 'Jn 6:51-58'],
          'B' => ['Éx 24:3-8', 'Sal 116:12-13, 15-18', 'Heb 9:11-15', 'Mc 14:12-16, 22-26'],
          _ => ['Gn 14:18-20', 'Sal 110:1-4', '1 Cor 11:23-26', 'Lc 9:11-17'],
        };
        return _buildFour(fmtDate, cycle, corpusRefs);
      case 'christ_the_king':
        final kingRefs = switch (cycle) {
          'A' => ['Ez 34:11-12, 15-17', 'Sal 23:1-3, 5-6', '1 Cor 15:20-26, 28', 'Mt 25:31-46'],
          'B' => ['Dan 7:13-14', 'Sal 93:1-2, 5', 'Apoc 1:5-8', 'Jn 18:33-37'],
          _ => ['2 Sam 5:1-3', 'Sal 122:1-5', 'Col 1:12-20', 'Lc 23:35-43'],
        };
        return _buildFour(fmtDate, cycle, kingRefs);
      case 'all_saints':
        return _buildFour(fmtDate, cycle, [
          'Apoc 7:2-4, 9-14',
          'Sal 24:1-6',
          '1 Jn 3:1-3',
          'Mt 5:1-12',
        ]);
      case 'immaculate_conception':
        return _buildFour(fmtDate, cycle, [
          'Gn 3:9-15, 20',
          'Sal 98:1-4',
          'Ef 1:3-6, 11-12',
          'Lc 1:26-38',
        ]);
      default:
        return const [];
    }
  }

  static List<DailyReading> _getVerifiedOrdinarySundayReadings(
    String fmtDate,
    int week,
    String cycle,
  ) {
    // Domingos verificados del Leccionario Romano (Semanas 28–34)
    const Map<int, Map<String, List<String>>> verifiedSundays = {
      28: {
        'A': ['Isa 25:6-10', 'Sal 23:1-6', 'Fil 4:12-14, 19-20', 'Mt 22:1-14'],
        'B': ['Sab 7:7-11', 'Sal 90:12-17', 'Heb 4:12-13', 'Mc 10:17-30'],
        'C': ['2 Re 5:14-17', 'Sal 98:1-4', '2 Tim 2:8-13', 'Lc 17:11-19'],
      },
      29: {
        'A': ['Isa 45:1, 4-6', 'Sal 96:1, 3-5, 7-10', '1 Tes 1:1-5', 'Mt 22:15-21'],
        'B': ['Isa 53:10-11', 'Sal 33:4-5, 18-20, 22', 'Heb 4:14-16', 'Mc 10:35-45'],
        'C': ['Éx 17:8-13', 'Sal 121:1-8', '2 Tim 3:14-4:2', 'Lc 18:1-8'],
      },
      30: {
        'A': ['Éx 22:20-26', 'Sal 18:2-4, 47, 51', '1 Tes 1:5-10', 'Mt 22:34-40'],
        'B': ['Jer 31:7-9', 'Sal 126:1-6', 'Heb 5:1-6', 'Mc 10:46-52'],
        'C': ['Eclo 35:12-14, 16-18', 'Sal 34:2-3, 17-19, 23', '2 Tim 4:6-8, 16-18', 'Lc 18:9-14'],
      },
      31: {
        'A': ['Mal 1:14-2:2, 8-10', 'Sal 131:1-3', '1 Tes 2:7-9, 13', 'Mt 23:1-12'],
        'B': ['Dt 6:2-6', 'Sal 18:2-4, 47, 51', 'Heb 7:23-28', 'Mc 12:28-34'],
        'C': ['Sab 11:22-12:2', 'Sal 145:1-2, 8-11, 13-14', '2 Tes 1:11-2:2', 'Lc 19:1-10'],
      },
      32: {
        'A': ['Sab 6:12-16', 'Sal 63:2-8', '1 Tes 4:13-18', 'Mt 25:1-13'],
        'B': ['1 Re 17:10-16', 'Sal 146:7-10', 'Heb 9:24-28', 'Mc 12:38-44'],
        'C': ['2 Mac 7:1-2, 9-14', 'Sal 17:1, 5-6, 8, 15', '2 Tes 2:16-3:5', 'Lc 20:27-38'],
      },
      33: {
        'A': ['Prov 31:10-13, 19-20, 30-31', 'Sal 128:1-5', '1 Tes 5:1-6', 'Mt 25:14-30'],
        'B': ['Dan 12:1-3', 'Sal 16:5, 8-11', 'Heb 10:11-14, 18', 'Mc 13:24-32'],
        'C': ['Mal 3:19-20', 'Sal 98:5-9', '2 Tes 3:7-12', 'Lc 21:5-19'],
      },
      34: {
        'A': ['Ez 34:11-12, 15-17', 'Sal 23:1-3, 5-6', '1 Cor 15:20-26, 28', 'Mt 25:31-46'],
        'B': ['Dan 7:13-14', 'Sal 93:1-2, 5', 'Apoc 1:5-8', 'Jn 18:33-37'],
        'C': ['2 Sam 5:1-3', 'Sal 122:1-5', 'Col 1:12-20', 'Lc 23:35-43'],
      },
    };

    final entry = verifiedSundays[week]?[cycle];
    if (entry != null && entry.length == 4) {
      return _buildFour(fmtDate, cycle, entry);
    }
    return const [];
  }

  static List<DailyReading> _getVerifiedOrdinaryWeekdayReadingsYearII(
    String fmtDate,
    int week,
    int weekday,
  ) {
    const Map<int, List<List<String>>> verifiedWeekdaysYearII = {
      31: [
        ['Fil 2:1-4', 'Sal 131:1-3', 'Lc 14:12-14'],
        ['Fil 2:5-11', 'Sal 22:26-32', 'Lc 14:15-24'],
        ['Fil 2:12-18', 'Sal 27:1, 4, 13-14', 'Lc 14:25-33'],
        ['Fil 3:3-8', 'Sal 105:2-7', 'Lc 15:1-10'],
        ['Fil 3:17-4:1', 'Sal 122:1-5', 'Lc 16:1-8'],
        ['Fil 4:10-19', 'Sal 112:1-2, 5-6, 9-10', 'Lc 16:9-15'],
      ],
      32: [
        ['Tit 1:1-9', 'Sal 24:1-6', 'Lc 17:1-6'],
        ['Tit 2:1-8, 11-14', 'Sal 37:3-4, 18, 23, 27, 29', 'Lc 17:7-10'],
        ['Tit 3:1-7', 'Sal 23:1-6', 'Lc 17:11-19'],
        ['Flm 7-20', 'Sal 146:7-10', 'Lc 17:20-25'],
        ['2 Jn 4-9', 'Sal 119:1-2, 10-11, 17-18', 'Lc 17:26-37'],
        ['3 Jn 5-8', 'Sal 112:1-6', 'Lc 18:1-8'],
      ],
    };

    final list = verifiedWeekdaysYearII[week];
    if (list == null || weekday < 1 || weekday > 6) return const [];
    final entry = list[weekday - 1];
    return [
      DailyReading(fecha: fmtDate, ciclo: 'II', tipo: 'primera', referencia: entry[0]),
      DailyReading(fecha: fmtDate, ciclo: 'II', tipo: 'salmo', referencia: entry[1]),
      DailyReading(fecha: fmtDate, ciclo: 'II', tipo: 'evangelio', referencia: entry[2]),
    ];
  }
}

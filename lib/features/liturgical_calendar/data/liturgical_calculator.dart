import '../models/liturgical_day.dart';
import 'liturgical_readings_data.dart';

/// Motor de cálculo del Calendario Litúrgico Católico Romano General.
///
/// Fuentes verificables implementadas:
/// - Algoritmo astronómico/eclesiástico Meeus/Jones/Butcher para el Computus pascual.
/// - Normas Universales sobre el Año Litúrgico y el Calendario Romano General (1969):
///   cálculo exacto de Adviento, Navidad, Cuaresma, Triduo Pascual, Pascua,
///   semanas del Tiempo Ordinario (conteo hacia atrás desde Cristo Rey) y solemnidades.
///
/// Política de integridad de lecturas:
/// - Nunca genera referencias bíblicas sintéticas ni aproximadas.
/// - Delega la obtención de lecturas verificadas a [LiturgicalReadingsData].
class LiturgicalCalculator {
  LiturgicalCalculator._();

  /// Calcula la fecha del Domingo de Pascua para un año gregoriano (Meeus/Jones/Butcher).
  static DateTime getEasterSunday(int year) {
    final int a = year % 19;
    final int b = year ~/ 100;
    final int c = year % 100;
    final int d = b ~/ 4;
    final int e = b % 4;
    final int f = (b + 8) ~/ 25;
    final int g = (b - f + 1) ~/ 3;
    final int h = (19 * a + b - d - g + 15) % 30;
    final int i = c ~/ 4;
    final int k = c % 4;
    final int l = (32 + 2 * e + 2 * i - h - k) % 7;
    final int m = (a + 11 * h + 22 * l) ~/ 451;
    final int month = (h + l - 7 * m + 114) ~/ 31;
    final int day = ((h + l - 7 * m + 114) % 31) + 1;
    return DateTime.utc(year, month, day);
  }

  /// Calcula el I Domingo de Adviento (4 domingos antes del 25 de diciembre).
  static DateTime getFirstSundayOfAdvent(int year) {
    final christmas = DateTime.utc(year, 12, 25);
    int daysToSunday = christmas.weekday % 7;
    if (daysToSunday == 0) daysToSunday = 7;
    final fourthSunday = christmas.subtract(Duration(days: daysToSunday));
    return fourthSunday.subtract(const Duration(days: 21));
  }

  /// Año litúrgico correspondiente a una fecha (inicia en el I Domingo de Adviento).
  static int getLiturgicalYear(DateTime inputDate) {
    final date = DateTime.utc(inputDate.year, inputDate.month, inputDate.day);
    final advent = getFirstSundayOfAdvent(date.year);
    if (!date.isBefore(advent)) {
      return date.year + 1;
    }
    return date.year;
  }

  /// Ciclo dominical (A, B, C).
  static String getSundayCycle(DateTime date) {
    final liturgicalYear = getLiturgicalYear(date);
    final remainder = liturgicalYear % 3;
    if (remainder == 1) return 'A';
    if (remainder == 2) return 'B';
    return 'C';
  }

  /// Ciclo ferial (I impar, II par).
  static String getWeekdayCycle(DateTime date) {
    final liturgicalYear = getLiturgicalYear(date);
    return (liturgicalYear % 2 == 0) ? 'II' : 'I';
  }

  /// Calcula la fecha del Bautismo del Señor (domingo después del 6 de enero).
  static DateTime getBaptismOfTheLord(int year) {
    final epiphany = DateTime.utc(year, 1, 6);
    final daysToSunday = (7 - epiphany.weekday) % 7;
    return epiphany.add(Duration(days: daysToSunday == 0 ? 7 : daysToSunday));
  }

  /// Calcula la fiesta de la Sagrada Familia (domingo dentro de la Octava de Navidad,
  /// o 30 de diciembre cuando Navidad cae en domingo).
  static DateTime getHolyFamily(int year) {
    final christmas = DateTime.utc(year, 12, 25);
    if (christmas.weekday == DateTime.sunday) {
      return DateTime.utc(year, 12, 30);
    }
    final daysToSunday = 7 - christmas.weekday;
    return christmas.add(Duration(days: daysToSunday));
  }

  /// Calcula el estado litúrgico completo y canónicamente verificado para cualquier fecha.
  static LiturgicalDay getLiturgicalDay(DateTime inputDate) {
    final date = DateTime.utc(inputDate.year, inputDate.month, inputDate.day);
    final year = date.year;

    final easter = getEasterSunday(year);
    final ashWednesday = easter.subtract(const Duration(days: 46));
    final firstSundayOfLent = easter.subtract(const Duration(days: 42));
    final palmSunday = easter.subtract(const Duration(days: 7));
    final holyThursday = easter.subtract(const Duration(days: 3));
    final goodFriday = easter.subtract(const Duration(days: 2));
    final holySaturday = easter.subtract(const Duration(days: 1));
    final ascension = easter.add(const Duration(days: 39));
    final pentecost = easter.add(const Duration(days: 49));
    final trinitySunday = pentecost.add(const Duration(days: 7));
    final corpusChristi = pentecost.add(const Duration(days: 11));
    final sacredHeart = pentecost.add(const Duration(days: 19));
    final advent = getFirstSundayOfAdvent(year);
    final christTheKing = advent.subtract(const Duration(days: 7));
    final christmas = DateTime.utc(year, 12, 25);
    final holyFamily = getHolyFamily(year);
    final epiphany = DateTime.utc(year, 1, 6);
    final baptism = getBaptismOfTheLord(year);

    final cicloDom = getSundayCycle(date);
    final cicloFer = getWeekdayCycle(date);

    LiturgicalDay buildDay({
      required String tiempo,
      required String celebracion,
      required String rango,
      required String colorNombre,
      int semanaTiempo = 1,
      String? celebrationKey,
    }) {
      final readings = LiturgicalReadingsData.getVerifiedReadings(
        date: date,
        season: tiempo,
        week: semanaTiempo,
        weekday: date.weekday,
        sundayCycle: cicloDom,
        weekdayCycle: cicloFer,
        celebrationKey: celebrationKey,
      );
      return LiturgicalDay(
        fecha: date,
        tiempo: tiempo,
        celebracion: celebracion,
        rango: rango,
        colorNombre: colorNombre,
        cicloDominical: cicloDom,
        cicloFerial: cicloFer,
        semanaTiempo: semanaTiempo,
        lecturas: readings,
        isOfficialLectionary: readings.isNotEmpty,
      );
    }

    // ==================== SOLEMNIDADES FIJAS UNIVERSALES ====================
    if (date.month == 1 && date.day == 1) {
      return buildDay(
        tiempo: 'Navidad',
        celebracion: 'Santa María, Madre de Dios',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'mary_mother_of_god',
      );
    }

    if (date.month == 12 && date.day == 25) {
      return buildDay(
        tiempo: 'Navidad',
        celebracion: 'La Natividad del Señor (Navidad)',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'christmas',
      );
    }

    if (date.month == 12 && date.day == 8 && date.weekday != DateTime.sunday) {
      return buildDay(
        tiempo: 'Adviento',
        celebracion: 'La Inmaculada Concepción de la Santísima Virgen María',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'immaculate_conception',
      );
    }

    if (date.month == 11 && date.day == 1) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'Todos los Santos',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'all_saints',
      );
    }

    // ==================== 1. TIEMPO DE ADVIENTO ====================
    if (!date.isBefore(advent) && date.isBefore(christmas)) {
      final daysSinceAdvent = date.difference(advent).inDays;
      final weekOfAdvent = (daysSinceAdvent ~/ 7) + 1;
      final isSunday = date.weekday == DateTime.sunday;
      final isGaudete = isSunday && weekOfAdvent == 3;

      return buildDay(
        tiempo: 'Adviento',
        celebracion: isSunday
            ? (isGaudete
                ? 'III Domingo de Adviento (Gaudete)'
                : 'Domingo $weekOfAdvent de Adviento')
            : 'Feria de Adviento, Semana $weekOfAdvent',
        rango: isSunday ? 'domingo' : 'feria',
        colorNombre: isGaudete ? 'rosa' : 'morado',
        semanaTiempo: weekOfAdvent,
      );
    }

    // ==================== 2. TIEMPO DE NAVIDAD ====================
    if ((date.month == 12 && date.day > 25) || !date.isAfter(baptism)) {
      if (date.isAtSameMomentAs(holyFamily)) {
        return buildDay(
          tiempo: 'Navidad',
          celebracion: 'La Sagrada Familia de Jesús, María y José',
          rango: 'fiesta',
          colorNombre: 'blanco',
        );
      }
      if (date.isAtSameMomentAs(epiphany)) {
        return buildDay(
          tiempo: 'Navidad',
          celebracion: 'La Epifanía del Señor',
          rango: 'solemnidad',
          colorNombre: 'blanco',
          celebrationKey: 'epiphany',
        );
      }
      if (date.isAtSameMomentAs(baptism)) {
        return buildDay(
          tiempo: 'Navidad',
          celebracion: 'El Bautismo del Señor',
          rango: 'fiesta',
          colorNombre: 'blanco',
        );
      }
      return buildDay(
        tiempo: 'Navidad',
        celebracion: 'Feria del Tiempo de Navidad',
        rango: 'feria',
        colorNombre: 'blanco',
      );
    }

    // ==================== 3. CUARESMA, SEMANA SANTA Y TRIDUO ====================
    if (!date.isBefore(ashWednesday) && date.isBefore(easter)) {
      if (date.isAtSameMomentAs(ashWednesday)) {
        return buildDay(
          tiempo: 'Cuaresma',
          celebracion: 'Miércoles de Ceniza',
          rango: 'feria',
          colorNombre: 'morado',
          semanaTiempo: 0,
          celebrationKey: 'ash_wednesday',
        );
      }

      if (date.isAtSameMomentAs(palmSunday)) {
        return buildDay(
          tiempo: 'Semana Santa',
          celebracion: 'Domingo de Ramos en la Pasión del Señor',
          rango: 'domingo',
          colorNombre: 'rojo',
          semanaTiempo: 6,
          celebrationKey: 'palm_sunday',
        );
      }

      if (date.isAtSameMomentAs(holyThursday)) {
        return buildDay(
          tiempo: 'Triduo Pascual',
          celebracion: 'Jueves Santo de la Cena del Señor',
          rango: 'solemnidad',
          colorNombre: 'blanco',
          semanaTiempo: 6,
          celebrationKey: 'holy_thursday',
        );
      }

      if (date.isAtSameMomentAs(goodFriday)) {
        return buildDay(
          tiempo: 'Triduo Pascual',
          celebracion: 'Viernes Santo de la Pasión del Señor',
          rango: 'solemnidad',
          colorNombre: 'rojo',
          semanaTiempo: 6,
          celebrationKey: 'good_friday',
        );
      }

      if (date.isAtSameMomentAs(holySaturday)) {
        return buildDay(
          tiempo: 'Triduo Pascual',
          celebracion: 'Sábado Santo (Vigilia Pascual)',
          rango: 'solemnidad',
          colorNombre: 'blanco',
          semanaTiempo: 6,
        );
      }

      // Solemnidades fijas durante Cuaresma (si no caen en domingo ni Semana Santa)
      if (date.isBefore(palmSunday) && date.weekday != DateTime.sunday) {
        if (date.month == 3 && date.day == 19) {
          return buildDay(
            tiempo: 'Cuaresma',
            celebracion: 'San José, Esposo de la Santísima Virgen María',
            rango: 'solemnidad',
            colorNombre: 'blanco',
          );
        }
        if (date.month == 3 && date.day == 25) {
          return buildDay(
            tiempo: 'Cuaresma',
            celebracion: 'La Anunciación del Señor',
            rango: 'solemnidad',
            colorNombre: 'blanco',
          );
        }
      }

      // Días después de Ceniza (jueves a sábado previos al I Domingo de Cuaresma)
      if (date.isBefore(firstSundayOfLent)) {
        return buildDay(
          tiempo: 'Cuaresma',
          celebracion: 'Feria después de Ceniza',
          rango: 'feria',
          colorNombre: 'morado',
          semanaTiempo: 0,
        );
      }

      // Semana exacta de Cuaresma contada desde el I Domingo de Cuaresma
      final daysSinceFirstSunday = date.difference(firstSundayOfLent).inDays;
      final weekOfLent = (daysSinceFirstSunday ~/ 7) + 1;
      final isSunday = date.weekday == DateTime.sunday;
      final isLaetare = isSunday && weekOfLent == 4;

      if (!date.isBefore(palmSunday)) {
        return buildDay(
          tiempo: 'Semana Santa',
          celebracion: 'Feria de Semana Santa',
          rango: 'feria',
          colorNombre: 'morado',
          semanaTiempo: 6,
        );
      }

      return buildDay(
        tiempo: 'Cuaresma',
        celebracion: isSunday
            ? (isLaetare
                ? 'IV Domingo de Cuaresma (Laetare)'
                : 'Domingo $weekOfLent de Cuaresma')
            : 'Feria de Cuaresma, Semana $weekOfLent',
        rango: isSunday ? 'domingo' : 'feria',
        colorNombre: isLaetare ? 'rosa' : 'morado',
        semanaTiempo: weekOfLent,
      );
    }

    // ==================== 4. TIEMPO DE PASCUA ====================
    if (!date.isBefore(easter) && !date.isAfter(pentecost)) {
      if (date.isAtSameMomentAs(easter)) {
        return buildDay(
          tiempo: 'Pascua',
          celebracion: 'Domingo de Resurrección del Señor',
          rango: 'solemnidad',
          colorNombre: 'blanco',
          semanaTiempo: 1,
          celebrationKey: 'easter_sunday',
        );
      }

      if (date.isAtSameMomentAs(ascension)) {
        return buildDay(
          tiempo: 'Pascua',
          celebracion: 'La Ascensión del Señor',
          rango: 'solemnidad',
          colorNombre: 'blanco',
          semanaTiempo: 6,
          celebrationKey: 'ascension',
        );
      }

      if (date.isAtSameMomentAs(pentecost)) {
        return buildDay(
          tiempo: 'Pascua',
          celebracion: 'Domingo de Pentecostés',
          rango: 'solemnidad',
          colorNombre: 'rojo',
          semanaTiempo: 8,
          celebrationKey: 'pentecost',
        );
      }

      final daysSinceEaster = date.difference(easter).inDays;
      final weekOfEaster = (daysSinceEaster ~/ 7) + 1;
      final isSunday = date.weekday == DateTime.sunday;

      return buildDay(
        tiempo: 'Pascua',
        celebracion: isSunday
            ? 'Domingo $weekOfEaster de Pascua'
            : (daysSinceEaster < 7
                ? 'Octava de Pascua'
                : 'Feria de Pascua, Semana $weekOfEaster'),
        rango: isSunday ? 'domingo' : (daysSinceEaster < 7 ? 'solemnidad' : 'feria'),
        colorNombre: 'blanco',
        semanaTiempo: weekOfEaster,
      );
    }

    // ==================== 5. TIEMPO ORDINARIO ====================
    if (date.isAtSameMomentAs(trinitySunday)) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'La Santísima Trinidad',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'most_holy_trinity',
      );
    }

    if (date.isAtSameMomentAs(corpusChristi)) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'El Santísimo Cuerpo y Sangre de Cristo (Corpus Christi)',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        celebrationKey: 'corpus_christi',
      );
    }

    if (date.isAtSameMomentAs(sacredHeart)) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'El Sagrado Corazón de Jesús',
        rango: 'solemnidad',
        colorNombre: 'blanco',
      );
    }

    if (date.isAtSameMomentAs(christTheKing)) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'Jesucristo, Rey del Universo',
        rango: 'solemnidad',
        colorNombre: 'blanco',
        semanaTiempo: 34,
        celebrationKey: 'christ_the_king',
      );
    }

    // Solemnidades fijas en Tiempo Ordinario
    if (date.month == 6 && date.day == 24) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'La Natividad de San Juan Bautista',
        rango: 'solemnidad',
        colorNombre: 'blanco',
      );
    }
    if (date.month == 6 && date.day == 29) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'Santos Pedro y Pablo, Apóstoles',
        rango: 'solemnidad',
        colorNombre: 'rojo',
      );
    }
    if (date.month == 8 && date.day == 15) {
      return buildDay(
        tiempo: 'Tiempo Ordinario',
        celebracion: 'La Asunción de la Santísima Virgen María',
        rango: 'solemnidad',
        colorNombre: 'blanco',
      );
    }

    final isSunday = date.weekday == DateTime.sunday;
    final int ordinaryWeek;
    if (date.isAfter(pentecost)) {
      // Conteo canónico hacia atrás desde Cristo Rey (Semana 34)
      final daysSinceSunday = date.weekday % 7; // Dom=0, Lun=1, ..., Sáb=6
      final sundayOfCurrentWeek = date.subtract(Duration(days: daysSinceSunday));
      final weeksBeforeChristTheKing =
          christTheKing.difference(sundayOfCurrentWeek).inDays ~/ 7;
      ordinaryWeek = (34 - weeksBeforeChristTheKing).clamp(1, 34);
    } else {
      // Primera parte del Tiempo Ordinario (inicia el lunes tras el Bautismo del Señor)
      final mondayAfterBaptism = baptism.add(const Duration(days: 1));
      final daysSinceMonday = date.difference(mondayAfterBaptism).inDays;
      ordinaryWeek = ((daysSinceMonday ~/ 7) + 1).clamp(1, 9);
    }

    return buildDay(
      tiempo: 'Tiempo Ordinario',
      celebracion: isSunday
          ? 'Domingo $ordinaryWeek del Tiempo Ordinario'
          : 'Feria del Tiempo Ordinario, Semana $ordinaryWeek',
      rango: isSunday ? 'domingo' : 'feria',
      colorNombre: 'verde',
      semanaTiempo: ordinaryWeek,
    );
  }
}

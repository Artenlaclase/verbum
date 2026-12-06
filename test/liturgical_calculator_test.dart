import 'package:flutter_test/flutter_test.dart';
import 'package:verbum/core/theme/liturgical_colors.dart';
import 'package:verbum/features/liturgical_calendar/data/liturgical_calculator.dart';
import 'package:verbum/features/liturgical_calendar/data/liturgical_readings_data.dart';
import 'package:verbum/features/liturgical_calendar/models/daily_reading.dart';

class _StubLectionaryProvider implements LectionaryProvider {
  @override
  List<DailyReading> getReadings({
    required DateTime date,
    required String season,
    required int week,
    required int weekday,
    required String sundayCycle,
    required String weekdayCycle,
    String? celebrationKey,
  }) {
    return [
      DailyReading(
        fecha: '${date.year}-${date.month}-${date.day}',
        ciclo: sundayCycle,
        tipo: 'evangelio',
        referencia: 'Jn 3:16',
      ),
    ];
  }
}

void main() {
  tearDown(() {
    LiturgicalReadingsData.registerAuthorizedProvider(null);
  });

  group('LiturgicalCalculator - Meeus/Jones/Butcher Computus y Ciclos', () {
    test('Calcula correctamente el Domingo de Pascua para años verificados', () {
      expect(LiturgicalCalculator.getEasterSunday(2024), DateTime.utc(2024, 3, 31));
      expect(LiturgicalCalculator.getEasterSunday(2025), DateTime.utc(2025, 4, 20));
      expect(LiturgicalCalculator.getEasterSunday(2026), DateTime.utc(2026, 4, 5));
      expect(LiturgicalCalculator.getEasterSunday(2027), DateTime.utc(2027, 3, 28));
    });

    test('Calcula ciclos A/B/C y I/II cambiando exactamente en I Domingo de Adviento', () {
      // 2026 antes de Adviento -> Año litúrgico 2026 -> 2026 % 3 = 1 (A), par (II)
      expect(LiturgicalCalculator.getSundayCycle(DateTime.utc(2026, 6, 15)), 'A');
      expect(LiturgicalCalculator.getWeekdayCycle(DateTime.utc(2026, 6, 15)), 'II');

      // I Domingo de Adviento 2026 = 29 de noviembre -> inicia Año litúrgico 2027 -> B / I
      final advent2026 = LiturgicalCalculator.getFirstSundayOfAdvent(2026);
      expect(advent2026, DateTime.utc(2026, 11, 29));
      expect(LiturgicalCalculator.getSundayCycle(advent2026), 'B');
      expect(LiturgicalCalculator.getWeekdayCycle(advent2026), 'I');
    });

    test('Navidad y Santa María Madre de Dios tienen rango solemnidad y color blanco', () {
      final maryMotherOfGod = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 1, 1));
      expect(maryMotherOfGod.celebracion, 'Santa María, Madre de Dios');
      expect(maryMotherOfGod.colorNombre, 'blanco');
      expect(maryMotherOfGod.color, LiturgicalColors.blanco);
      expect(maryMotherOfGod.isSolemnidad, true);

      final christmas = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 12, 25));
      expect(christmas.celebracion.contains('Natividad'), true);
      expect(christmas.colorNombre, 'blanco');
      expect(christmas.color, LiturgicalColors.blanco);
      expect(christmas.isSolemnidad, true);
    });

    test('Cuaresma calcula semanas exactas sin desfase a mitad de semana', () {
      // 2026: Pascua = 5 abril -> Miércoles de Ceniza = 18 febrero -> I Domingo = 22 febrero
      final ash = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 2, 18));
      expect(ash.celebracion, 'Miércoles de Ceniza');
      expect(ash.colorNombre, 'morado');
      expect(ash.semanaTiempo, 0);

      final firstSunday = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 2, 22));
      expect(firstSunday.celebracion, 'Domingo 1 de Cuaresma');
      expect(firstSunday.semanaTiempo, 1);

      // Jueves 26 febrero 2026 debe seguir en Semana 1 de Cuaresma (antes daba Semana 2)
      final thursdayWeek1 = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 2, 26));
      expect(thursdayWeek1.semanaTiempo, 1);
      expect(thursdayWeek1.celebracion, 'Feria de Cuaresma, Semana 1');

      // IV Domingo de Cuaresma (Laetare) = 15 marzo 2026 -> rosa
      final laetare = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 3, 15));
      expect(laetare.colorNombre, 'rosa');
      expect(laetare.celebracion, contains('Laetare'));
    });

    test('Triduo Pascual y solemnidades móviles posteriores a Pascua (2026)', () {
      final holyThursday = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 4, 2));
      expect(holyThursday.celebracion, contains('Jueves Santo'));
      expect(holyThursday.colorNombre, 'blanco');

      final goodFriday = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 4, 3));
      expect(goodFriday.celebracion, contains('Viernes Santo'));
      expect(goodFriday.colorNombre, 'rojo');

      final holySaturday = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 4, 4));
      expect(holySaturday.celebracion, contains('Sábado Santo'));

      final ascension = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 5, 14));
      expect(ascension.celebracion, 'La Ascensión del Señor');

      final pentecost = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 5, 24));
      expect(pentecost.celebracion, 'Domingo de Pentecostés');
      expect(pentecost.colorNombre, 'rojo');

      final trinity = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 5, 31));
      expect(trinity.celebracion, 'La Santísima Trinidad');

      final corpus = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 6, 4));
      expect(corpus.celebracion, contains('Corpus Christi'));
    });

    test('Tiempo Ordinario cuenta hacia atrás desde Cristo Rey (Semana 34)', () {
      // 2026: Adviento = 29 nov -> Cristo Rey = 22 nov (Semana 34) -> 15 nov = Semana 33
      final christKing = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 11, 22));
      expect(christKing.celebracion, 'Jesucristo, Rey del Universo');
      expect(christKing.semanaTiempo, 34);
      expect(christKing.lecturas.last.referencia, 'Mt 25:31-46'); // Ciclo A

      final sunday33 = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 11, 15));
      expect(sunday33.semanaTiempo, 33);
      expect(sunday33.isDomingo, true);
    });

    test('Nunca inventa referencias en fechas sin leccionario y soporta proveedor autorizado', () {
      // Una feria de Tiempo Ordinario sin entrada verificada (ej. 10 junio 2026) debe retornar lista vacía
      final unverifiedDay = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 6, 10));
      expect(unverifiedDay.lecturas, isEmpty);
      expect(unverifiedDay.hasVerifiedReadings, false);

      // Al registrar un proveedor autorizado externo, el calendario lo utiliza sin cambios
      LiturgicalReadingsData.registerAuthorizedProvider(_StubLectionaryProvider());
      final withProvider = LiturgicalCalculator.getLiturgicalDay(DateTime.utc(2026, 6, 10));
      expect(withProvider.lecturas.length, 1);
      expect(withProvider.lecturas.first.referencia, 'Jn 3:16');
      expect(withProvider.isOfficialLectionary, true);
    });
  });
}

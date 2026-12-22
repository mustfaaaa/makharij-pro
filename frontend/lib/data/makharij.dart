import 'dart:ui' show Offset;

/// The five areas of the head where letters are made, as the makhraj diagram
/// colours them. The throat is one area drawn in three bands, deepest first.
enum MakhrajArea { jawf, halqDeep, halqMiddle, halqNear, lisaan, shafatain, khayshum }

/// One makhraj: where a group of letters is made.
///
/// [id]s are the backend's (`MAKHRAJ_LABELS` in backend/app/tajweed_reference.py,
/// which the recitation verdicts use), plus `jawf` for the madd letters, which
/// the backend does not label because it never flags them. [point] is in the
/// diagram's design box (`MakhrajHead`): the spot the tongue, lip or throat
/// meets -- on a tooth, the gum ridge, the palate or a lip. A profile drawing
/// cannot show the side of the tongue, so ض is placed on the upper back teeth
/// it presses against, and the diagram's close-up shows it from below. [part] names that
/// spot on the diagram.
class Makhraj {
  final String id;
  final String name;
  final String nameAr;
  final String letters;
  final MakhrajArea area;
  final Offset? point;
  final String? part;
  const Makhraj(this.id, this.name, this.nameAr, this.letters, this.area, this.point, {this.part});
}

const Map<String, Makhraj> makharij = {
  'jawf': Makhraj('jawf', 'The open mouth and throat', 'الجوف', 'ا و ي', MakhrajArea.jawf, null),
  'aqsal_halq': Makhraj('aqsal_halq', 'Deepest throat', 'أقصى الحلق', 'ء ه', MakhrajArea.halqDeep, Offset(148, 347),
      part: 'Voice box'),
  'wasat_al_halq': Makhraj('wasat_al_halq', 'Middle of the throat', 'وسط الحلق', 'ع ح', MakhrajArea.halqMiddle,
      Offset(165, 300), part: 'Middle of the throat'),
  'adnal_halq': Makhraj('adnal_halq', 'Nearest part of the throat', 'أدنى الحلق', 'غ خ', MakhrajArea.halqNear,
      Offset(156.4, 250), part: 'Top of the throat'),
  'aqsal_lisan_qaf': Makhraj('aqsal_lisan_qaf', 'Back of the tongue on the soft palate', 'أقصى اللسان', 'ق',
      MakhrajArea.lisaan, Offset(148.6, 236.6), part: 'Soft palate'),
  'aqsal_lisan_kaf': Makhraj('aqsal_lisan_kaf', 'Back of the tongue, a little forward', 'أقصى اللسان', 'ك',
      MakhrajArea.lisaan, Offset(133.2, 232.4), part: 'Back of the hard palate'),
  'wasat_al_lisan': Makhraj('wasat_al_lisan', 'Middle of the tongue on the hard palate', 'وسط اللسان', 'ج ش ي',
      MakhrajArea.lisaan, Offset(108, 229.4), part: 'Middle of the hard palate'),
  'janib_al_lisan': Makhraj('janib_al_lisan', 'Side of the tongue on the upper back teeth', 'حافة اللسان', 'ض',
      MakhrajArea.lisaan, Offset(110, 241.6), part: 'Upper back teeth (side)'),
  'taraf_al_lisan_lam': Makhraj('taraf_al_lisan_lam', 'Edge of the tongue tip on the gums', 'طرف اللسان', 'ل',
      MakhrajArea.lisaan, Offset(79.4, 238.1), part: 'Gums of the front teeth'),
  'taraf_al_lisan_noon': Makhraj('taraf_al_lisan_noon', 'Tongue tip on the gums, nearer the teeth', 'طرف اللسان', 'ن',
      MakhrajArea.lisaan, Offset(75, 240), part: 'Gums, nearer the teeth'),
  'taraf_al_lisan_reh': Makhraj('taraf_al_lisan_reh', 'Top of the tongue tip on the gums', 'طرف اللسان', 'ر',
      MakhrajArea.lisaan, Offset(77.4, 239.1), part: 'Gums, a little further in'),
  'taraf_al_lisan_tdt': Makhraj('taraf_al_lisan_tdt', 'Tongue tip on the roots of the upper front teeth', 'طرف اللسان',
      'ط د ت', MakhrajArea.lisaan, Offset(72.7, 241.6), part: 'Roots of the upper front teeth'),
  'taraf_al_lisan_szs': Makhraj('taraf_al_lisan_szs', 'Tongue tip by the lower front teeth', 'طرف اللسان', 'ص ز س',
      MakhrajArea.lisaan, Offset(71.4, 255.7), part: 'Lower front teeth'),
  'taraf_al_lisan_thdhz': Makhraj('taraf_al_lisan_thdhz', 'Tongue tip on the tips of the upper front teeth', 'طرف اللسان',
      'ظ ذ ث', MakhrajArea.lisaan, Offset(66.6, 252.9), part: 'Tips of the upper front teeth'),
  'batn_ush_shafah': Makhraj('batn_ush_shafah', 'Inside of the lower lip on the upper front teeth', 'بطن الشفة', 'ف',
      MakhrajArea.shafatain, Offset(66.9, 252.4), part: 'Upper teeth on the lower lip'),
  'ash_shafatain': Makhraj('ash_shafatain', 'Both lips', 'الشفتان', 'ب م و', MakhrajArea.shafatain, Offset(56.5, 252),
      part: 'Both lips'),
};

/// The areas in the order the diagram's legend names them.
const List<(MakhrajArea, String)> makhrajLegend = [
  (MakhrajArea.jawf, 'Jawf'),
  (MakhrajArea.halqNear, 'Halq'),
  (MakhrajArea.lisaan, 'Lisaan'),
  (MakhrajArea.shafatain, 'Shafatain'),
  (MakhrajArea.khayshum, 'Khayshum'),
];

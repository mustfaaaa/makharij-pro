part of 'makhraj_head.dart';

// The head cut down the middle, drawn as an anatomical plate: bone, teeth and
// gums, the nose with its shelves, the palate, the tongue with its muscle, the
// throat down to the windpipe, and the spine behind it.
//
// Everything is in the design's own units, about 0.9 mm each, facing left.
// What never moves is painted once and kept as an image; the lips, the jaw,
// the tongue, the soft palate, the epiglottis and the vocal folds are painted
// for every frame.

/// The colours of the plate's tissues.
class _Tissue {
  final Color skin, skinEdge, fat, flesh, fleshDeep;
  final Color bone, boneEdge, marrow, disc;
  final Color cavity, cavityDeep, lining, liningDeep;
  final Color tongue, tongueTop, tongueDeep, fibre;
  final Color lip, lipDeep, gum, gumDeep;
  final Color enamel, enamelShade, dentine;
  final Color cartilage, cartilageEdge, fold;
  final Color brain, backdrop, backdropEdge;
  final Color label, labelText;
  const _Tissue({
    required this.skin,
    required this.skinEdge,
    required this.fat,
    required this.flesh,
    required this.fleshDeep,
    required this.bone,
    required this.boneEdge,
    required this.marrow,
    required this.disc,
    required this.cavity,
    required this.cavityDeep,
    required this.lining,
    required this.liningDeep,
    required this.tongue,
    required this.tongueTop,
    required this.tongueDeep,
    required this.fibre,
    required this.lip,
    required this.lipDeep,
    required this.gum,
    required this.gumDeep,
    required this.enamel,
    required this.enamelShade,
    required this.dentine,
    required this.cartilage,
    required this.cartilageEdge,
    required this.fold,
    required this.brain,
    required this.backdrop,
    required this.backdropEdge,
    required this.label,
    required this.labelText,
  });

  static const light = _Tissue(
    skin: Color(0xFFE3AE8B),
    skinEdge: Color(0xFFA36A4C),
    fat: Color(0xFFF6DCBB),
    flesh: Color(0xFFE2A08E),
    fleshDeep: Color(0xFFC1705F),
    bone: Color(0xFFF7ECD2),
    boneEdge: Color(0xFFC3A877),
    marrow: Color(0xFFE2C795),
    disc: Color(0xFFD3DBD6),
    cavity: Color(0xFF7A3436),
    cavityDeep: Color(0xFF3A1417),
    lining: Color(0xFFE8A49B),
    liningDeep: Color(0xFFB9605E),
    tongue: Color(0xFFDB7A72),
    tongueTop: Color(0xFFF2A79B),
    tongueDeep: Color(0xFFA14646),
    fibre: Color(0xFF8E3638),
    lip: Color(0xFFD9756E),
    lipDeep: Color(0xFFA94747),
    gum: Color(0xFFE88F8B),
    gumDeep: Color(0xFFC0605F),
    enamel: Color(0xFFFFFEF9),
    enamelShade: Color(0xFFC9CDCE),
    dentine: Color(0xFFEBD9AC),
    cartilage: Color(0xFFD8E3E0),
    cartilageEdge: Color(0xFF8FA8A6),
    fold: Color(0xFFFFF4E4),
    brain: Color(0xFFEBCFC0),
    backdrop: Color(0xFFFBF7EE),
    backdropEdge: Color(0xFFE9DFCB),
    label: Color(0xF2FFFDF7),
    labelText: Color(0xFF2B2A26),
  );

  static const dark = _Tissue(
    skin: Color(0xFFC79473),
    skinEdge: Color(0xFFE2B795),
    fat: Color(0xFFD9BC98),
    flesh: Color(0xFFC08272),
    fleshDeep: Color(0xFF9C5548),
    bone: Color(0xFFE6D8B9),
    boneEdge: Color(0xFFA48A5D),
    marrow: Color(0xFFC6AB79),
    disc: Color(0xFFAFBBB6),
    cavity: Color(0xFF5E2629),
    cavityDeep: Color(0xFF230B0E),
    lining: Color(0xFFCB857D),
    liningDeep: Color(0xFF964A49),
    tongue: Color(0xFFC96760),
    tongueTop: Color(0xFFE6978B),
    tongueDeep: Color(0xFF853536),
    fibre: Color(0xFF6F2628),
    lip: Color(0xFFC4615B),
    lipDeep: Color(0xFF8D3738),
    gum: Color(0xFFCF7672),
    gumDeep: Color(0xFFA04B4B),
    enamel: Color(0xFFF5F2EA),
    enamelShade: Color(0xFFB2B6B8),
    dentine: Color(0xFFD5C08F),
    cartilage: Color(0xFFB9C9C6),
    cartilageEdge: Color(0xFF6F8785),
    fold: Color(0xFFF6E8D6),
    brain: Color(0xFFB79283),
    backdrop: Color(0xFF1D2A2A),
    backdropEdge: Color(0xFF0F1717),
    label: Color(0xEE111B1B),
    labelText: Color(0xFFF4EEDF),
  );
}

/// How the moving parts stand at one moment, and the shapes they make then.
class _Stance {
  final List<double> tongue;

  /// The mouth's opening: the jaw turned down, 0..1.
  final double jaw;

  /// The lips: pressed together, parted, the lower one risen to the upper
  /// teeth, and both pushed forward and rounded.
  final double lipClose, lipPart, lowerLipUp, round;

  /// The soft palate: 0 hangs, and the nose is open; 1 raised against the back
  /// of the throat, and the nose is shut.
  final double velum;

  /// The vocal folds: 0 apart, 1 shut.
  final double folds;

  /// The epiglottis drawn back towards the wall of the throat, as for ع ح.
  final double squeeze;

  _Stance({
    required this.tongue,
    this.jaw = 0,
    this.lipClose = 0,
    this.lipPart = 0,
    this.lowerLipUp = 0,
    this.round = 0,
    this.velum = 0,
    this.folds = 0,
    this.squeeze = 0,
  });

  late final double phi = -_jawMax * jaw.clamp(0.0, 1.0);

  // Each is needed by the head and by its close-up, so it is made once.
  late final Path face = _facePath(this);

  /// The face's outline, broken where the lips part.
  late final Path faceEdge = _faceUpper.build(map: (p) => _faceUp(p, this))..addPath(_faceLower.build(map: (p) => _faceDown(p, this)), Offset.zero);
  late final Path mouth = _mouthPath(this);
  late final Path top = _tongueLine(tongue);
  late final Path body = _tongueBody(tongue);
  late final Path softPalate = _velumPath(velum);
  late final Path softPalateUnder = _velumUnder(velum);
  late final Path epiglottis = _epiglottisPath(squeeze);
  late final Path upperLip = _upperLipData.build(map: (p) => _faceUp(p, this));
  late final Path lowerLip = _lowerLipData.build(map: (p) => _faceDown(p, this));
  late final Path lowerCrown = phi == 0 ? _pLowerCrown : _pLowerCrown.transform(_jawMatrix(phi));
}

// ── the outline of the face ─────────────────────────────────────────────────

/// From the nape over the head and down the face to where the lips meet.
final _PathData _faceUpper = _PathData.parse('M216 420 C214 384 215 352 222 328 C229 304 246 288 250 252 '
    'C254 206 246 160 226 126 L72 126 C67 140 61.8 152 60.4 162 C59.6 168 62.4 173 63.4 178 C62 186 55 196 48.4 206.4 '
    'C44 213 37.6 217 37 222.4 C36.8 227 40 229.7 44 229.9 C47.6 230 50.8 231 53.8 233.2 C55.6 236 54.6 239.4 52.6 241.8 '
    'C50.2 243.6 49.4 246 50.4 248.4 C51.6 250.6 54 251.4 56.5 251.8');

/// From the lips over the chin and down the front of the neck.
final _PathData _faceLower = _PathData.parse('M56.5 251.8 C54 252.4 51.8 253.6 51.2 256.4 C50.9 259.6 53.2 262.4 56 264.6 '
    'C59 267 60 269.6 59 273 C57.4 277.4 56.2 281.6 56.6 286 C57.2 292.6 62 298 70 299.8 C80 301.6 92 301 104 304.6 '
    'C114 307.8 121 314 123.2 322 C125 329.6 121.6 336 123 343 C124.6 349 128.4 354 129 364 C129.4 380 128.6 400 128 420');

/// Each lip in section, from the red outside to the wet inside by the teeth.
final _PathData _upperLipData = _PathData.parse('M52.6 241.8 C50.2 243.6 49.4 246 50.4 248.4 C51.6 250.6 54 251.4 56.5 251.8 '
    'C59.4 252.2 62.6 252.2 64.4 251 C65 247.6 64.7 243.6 65 239.6 C64 236.2 60.6 234.8 57.4 235.8 C55.2 237 53.9 239.6 52.6 241.8 Z');
final _PathData _lowerLipData = _PathData.parse('M56.5 251.8 C54 252.4 51.8 253.6 51.2 256.4 C50.9 259.6 53.2 262.4 56 264.6 '
    'C58.6 266.8 62 268 65.6 267 C66.6 262.6 66.4 258.6 65.8 254.2 C63.2 252.4 59.6 251.8 56.5 251.8 Z');

/// The round muscle inside each lip.
final _PathData _upperLipMuscle =
    _PathData.parse('M57.4 238.4 C54.8 241 53.6 245 54.8 247.6 C57 249.6 60.6 249.4 61.8 247.2 C62.6 243.8 62 239.6 60.4 237.6 C59.4 236.8 58.2 237.4 57.4 238.4 Z');
final _PathData _lowerLipMuscle =
    _PathData.parse('M55.2 255.6 C54.2 258.4 56 261.8 59 264 C61.4 265.2 63 264 63.2 261.4 C63.2 258.4 62.4 255.8 60.4 254.6 C58.4 253.8 56 254 55.2 255.6 Z');

double _smooth(double x) {
  final c = x.clamp(0.0, 1.0);
  return c * c * (3 - 2 * c);
}

/// Where a point of the face goes in [s]: with the jaw below the lips, and
/// with the lip it belongs to.
Offset _faceUp(Offset p, _Stance s) {
  final w = _smooth((p.dy - 232.5) / 8.5) * (p.dx < 70 ? 1 : 0);
  if (w == 0) return p;
  final up = s.lowerLipUp, r = s.round;
  return p + Offset(-3.6 * r + 0.5 * up, 0.7 * s.lipClose - 1.1 * s.lipPart * (1 - r) - 2.4 * up + 0.4 * r) * w;
}

Offset _faceDown(Offset p, _Stance s) {
  final q = _turn(p, s.phi * _chinWeight(p.dx));
  final w = _smooth((274 - p.dy) / 10) * (p.dx < 70 ? 1 : 0);
  if (w == 0) return q;
  final up = s.lowerLipUp, r = s.round;
  return q + Offset(5.6 * up - 3.4 * r, -0.8 * s.lipClose + 1.0 * s.lipPart * (1 - r) * (1 - up) - 1.5 * up - 3.0 * r) * w;
}

Path _facePath(_Stance s) {
  final path = _faceUpper.build(map: (p) => _faceUp(p, s));
  _faceLower.addTo(path, map: (p) => _faceDown(p, s), join: true);
  return path..close();
}

// ── what stays put ──────────────────────────────────────────────────────────

final Path _pSkullBase = _svg('M78 120 C71 142 66.6 156 66 166 C66 174 67.6 180 66 186 C63.6 192 59 198.6 56.4 203 '
    'C59.6 203.4 63.6 199 67 194.6 C74 186.6 88 178.4 106 178.6 C118 178.6 128 182 132.6 190 C136 198 146 202 156 203.4 '
    'C164 205 170.6 211 173.6 219 C176 225 180 229 185 229.6 C188.4 227 186.6 221 183 215 C177 204 169.6 190 163 179.6 '
    'C159 174 154 172.6 150 175.4 C146 178.6 140 178 137 173.4 C133 168.4 122 167.6 110 168.4 C98 169.4 90 169 86.6 163 '
    'C84.6 156 87.6 142 93 120 Z');
final Path _pBrain = _svg('M93 120 C87.6 142 84.6 156 86.6 163 C90 169 98 169.4 110 168.4 C122 167.6 133 168.4 137 173.4 '
    'C140 178 146 178.6 150 175.4 C154 172.6 159 174 163 179.6 C169.6 190 177 204 183 215 C188 226 196 236 203 236 '
    'C222 234 240 214 240 180 L236 120 Z');
final Path _pFrontalSinus = _svg('M72.4 158 C74 150 79 146 81.2 149 C82.2 156 79.6 166 76 171.4 C72.6 172.8 71.4 165 72.4 158 Z');
final Path _pSphenoidSinus = _svg('M131.4 180.4 C137 177.8 148 180 152 186.6 C155 192.4 153 197.2 147.6 197.4 '
    'C141 197.4 134.6 192.6 132.2 187.4 C130.8 184.4 130.4 181.8 131.4 180.4 Z');

/// The nose's inside, from the nostril back to the top of the throat.
final Path _pNose = _svg('M46.4 229.8 C45 225 47 219.6 51 216 C55 209 61 200 68 192.6 C76 185 92 181.4 107 181.6 '
    'C119 182 127.4 186 131 193 C133.6 199.4 140 204 150 205.6 C160 207.2 166.6 213 167.2 224 L168.6 264 '
    'C158 262 150 246 140 229 C136 226.6 133.6 222.8 131 221.4 C114 219.6 96 220 80 219.8 C72 219.6 66 219.8 61 221.2 '
    'C56.6 222.8 54.4 226 53 230.6 C50.6 230.4 48.6 230 46.4 229.8 Z');

/// The three shelves of the nose's side wall, lowest first.
final List<Path> _pShelves = [
  _svg('M65 213 C73 206.8 92 205.2 110 207.6 C120 209.2 126 212 125 214.9 C118 218 98 217.6 82 217.2 C73 217 65.4 216.4 65 213 Z'),
  _svg('M77 202 C85 196.4 102 194.8 114 197.4 C122 199.2 126.4 202 124.8 204.2 C116 206.2 100 204.8 90 205.2 C82 205.4 76.6 204.8 77 202 Z'),
  _svg('M94 191.6 C101 188.4 112 188.4 119 191.2 C122 192.8 121.4 194.6 118.6 195 C110 195.6 100 195 95 194.2 C93 193.6 92.8 192.3 94 191.6 Z'),
];

/// The bone of the hard palate, down into the ridge the teeth stand in.
final Path _pPalateBone = _svg('M61.6 223 C66 221.8 72 222.8 80 223 C96 223.2 114 222.6 130 224.4 C132.4 225 132.4 227.4 130.4 227.8 '
    'C120 226.2 104 225.8 94 227.2 C86 228.8 82 231.8 78.6 234.8 C76 236.8 73 237.8 70 237.4 C67 237 65.6 236 65.4 233.6 '
    'C65.8 230 64.6 226 61.6 223 Z');

/// The soft lining under it, down to the palate's own line.
final Path _pPalateLining = _svg('M73.5 240 C76 239.6 78.5 238.6 81 236.6 C86 232.6 94 229.6 106 229 C116 228.5 126 229.5 133 232 '
    'L133 223 C114 221 90 221 70 222 L64.6 236 C66 239 70 240.4 73.5 240 Z');
final Path _pUpperGumFront = _svg('M65.5 241 C64.4 237 63.9 232.6 64.2 228.4 C65.8 229.6 66.8 233 67.2 236.4 C67.4 238.6 66.8 240.4 65.5 241 Z');
final Path _pLowerGums = _svg('M67.3 264.6 C65.6 267.6 64.4 271.4 64 275.6 C66 274.8 67.6 271 68.2 267 Z '
    'M73.6 264.8 C75.6 265.8 77.8 268 79 271.4 C77.4 272.2 75.2 270 74 267.2 Z');

/// The upper front tooth: its crown, and the root in the bone.
final Path _pUpperCrown = _svg(_dUpperIncisor);
final Path _pUpperRoot = _svg('M65.6 239.4 C67 233 71 227 76.4 224 C78.4 224 78.4 226 77.6 228 C76 232.4 74.8 236.4 73.8 240.2 C71 239.4 68 239 65.6 239.4 Z');
final Path _pUpperPulp = _svg('M69.2 246 C69.4 239 71.8 231 76 226');
final Path _pLowerCrown = _svg(_dLowerIncisor);
final Path _pLowerRoot = _svg('M67.6 266.4 C68 272 69.6 277.6 72.4 281.4 C74 281.6 74.8 280 74.8 278 C75 274 74.8 270 74.2 266.4 C72 267 69.8 267 67.6 266.4 Z');
final Path _pLowerPulp = _svg('M69.8 260 C70.4 267 71.4 273 73 278.6');

/// The jawbone at the chin.
final Path _pJawbone = _svg('M68 268.4 C64.8 274 62.4 281 63 287 C63.8 293 69 296 74 295.6 C79.6 295 82.4 290 81.4 284 '
    'C80.6 278 78.2 272.6 76.6 268.8 C73.6 267.2 70.6 267.2 68 268.4 Z');

/// A tooth of the far side, [w] wide from [x], standing at [root] with its
/// biting edge at [edge]. It ends as its kind does: flat for a cutting tooth,
/// in one point for the eye tooth, in two for those behind.
Path _farTooth(double x, double w, double root, double edge, {int points = 2}) {
  final s = edge > root ? 1.0 : -1.0;
  final bite = switch (points) {
    0 => 'C${x + 0.9} ${edge + 0.1 * s} ${x + 1.4} ${edge + 0.2 * s} ${x + w * 0.5} ${edge + 0.2 * s} '
        'C${x + w - 1.4} ${edge + 0.2 * s} ${x + w - 0.9} ${edge + 0.1 * s} ${x + w - 0.7} ${edge - 1.2 * s} ',
    1 => 'C${x + w * 0.2} ${edge + 0.2 * s} ${x + w * 0.36} ${edge + 1.2 * s} ${x + w * 0.5} ${edge + 1.4 * s} '
        'C${x + w * 0.64} ${edge + 1.2 * s} ${x + w * 0.8} ${edge + 0.2 * s} ${x + w - 0.7} ${edge - 1.2 * s} ',
    _ => 'C${x + w * 0.22} ${edge + 0.6 * s} ${x + w * 0.34} ${edge + 0.4 * s} ${x + w * 0.5} ${edge - 0.9 * s} '
        'C${x + w * 0.66} ${edge + 0.4 * s} ${x + w * 0.8} ${edge + 0.5 * s} ${x + w - 0.7} ${edge - 1.2 * s} ',
  };
  return _svg('M${x + 0.6} $root C$x ${root + 4 * s} ${x - 0.1} ${edge - 4 * s} ${x + 0.7} ${edge - 1.2 * s} $bite'
      'C${x + w + 0.1} ${edge - 4 * s} ${x + w} ${root + 4 * s} ${x + w - 0.6} $root Z');
}

/// The upper teeth of the far side, from the one beside the front tooth back:
/// with it, the eight of one side. They are beside the cut, not in it, so they
/// stand in the mouth's shade.
final List<Path> _pFarTeeth = [
  _farTooth(70.6, 6.4, 239.4, 250.8, points: 0),
  _farTooth(77.4, 6.6, 238.0, 249.6, points: 1),
  _farTooth(84.4, 6.8, 234.4, 247.4),
  _farTooth(91.6, 6.8, 232.6, 246.4),
  _farTooth(98.8, 10.0, 231.6, 245.8),
  _farTooth(109.2, 9.8, 231.4, 245.2),
  _farTooth(119.4, 8.8, 232.2, 244.6),
];

/// The first of them that the tongue's side reaches for ض.
const int _firstMolar = 2;

/// The lower teeth of the far side, which go with the jaw: under the tongue,
/// in the mouth's shade.
final List<Path> _pFarLowerTeeth = [
  _farTooth(70.6, 5.8, 266.0, 253.9, points: 0),
  _farTooth(76.8, 6.6, 266.4, 253.6, points: 1),
  _farTooth(83.8, 6.8, 266.6, 253.4),
  _farTooth(91.0, 6.9, 266.6, 253.2),
  _farTooth(98.3, 10.2, 266.4, 252.8),
  _farTooth(108.9, 10.0, 265.8, 252.3),
  _farTooth(119.3, 9.0, 265.0, 251.7),
];
final Path _pFarLowerGum = _svg('M74 265 C76 264.6 77.4 265.4 80 265.2 C82 266.8 83 264.4 84 264.6 C86 267 89 267 91 264.8 C93 267 96 267 98.2 264.6 '
    'C101 267 106 266.8 108.8 264.2 C112 266.4 116.4 266 119.2 263.6 C122 265.6 126 265.2 128.6 262.6 C132.4 263.4 134 268.6 132 274 C130.6 278 127.4 281 123 281.4 C112 278 98 276 74 274 Z');

/// The floor of the mouth, from behind the chin to the root of the tongue.
final _PathData _mouthFloor = _PathData.parse('M75 269 C80 273 88 274 98 275 C114 277 128 284 137.6 299 L139 312 L128.6 309 C112 303.6 96 295.6 80 284 Z');
final _PathData _mouthFloorTop = _PathData.parse('M75 269 C80 273 88 274 98 275 C114 277 128 284 137.6 299');

/// How far a point of the floor goes down with the jaw.
double _floorWeight(double x) => ((160 - x) / 45).clamp(0.0, 1.0);

/// The air of the throat: behind the soft palate and the tongue, past the
/// epiglottis, between the vocal folds and down the windpipe. The slit behind
/// is the gullet, which is shut but for swallowing.
final Path _pThroat = _svg('M150 206 L167 213 C168 232 169 262 168.6 290 C168.4 304 167.8 314 166.8 322 C166.2 334 165.8 346 165.6 358 '
    'L163.8 358 C163.4 344 163 334 161.6 327.4 C159.6 323.6 157.2 325 156.7 330 C156.1 336 155.9 341 155.7 346 '
    'C155.3 352 154.7 360 154.5 372 L154 420 L137 420 L137.6 372 C138 360 138.6 352 139.4 346 C139.8 340 140.6 334 143 328 '
    'C146 321 149 318 150.6 312 C151.4 300 151.4 290 151 279 C151 262 150 246 146 236 Z');
final Path _pThroatBack = _svg('M167 213 C168 232 169 262 168.6 290 C168.4 304 167.8 314 166.8 322 C166.2 334 165.8 346 165.6 358');
final Path _pGullet = _svg('M164.7 356 C164.6 380 165 400 165 420');
final Path _pBackWall = _svg('M166 208 C172 214 175 222 175.4 232 C175.8 262 174.4 292 173.4 322 C173.4 352 175.6 386 177 420 '
    'L164.6 420 C164.6 392 164.6 372 165.6 356 C166.6 334 168.4 312 168.6 290 C169 262 168.4 236 166 208 Z');

final Path _pThyroid = _svg('M128.6 322 C131.4 321.6 134.4 326 135.8 332 C137 339 137.4 345 136.8 349 C135 351 132.2 350 130.6 346 C128.4 339 127 330 128.6 322 Z');
final Path _pCricoidFront = _svg('M134 355 C136.4 354 137.6 356.6 137.4 361 C137 365.4 134.6 366 133.6 363 C132.8 360 132.8 356.4 134 355 Z');
final Path _pCricoidBack = _svg('M157.4 337 C160.4 336 162.8 339 163 346 C163 353 161.6 360 158.8 361 C156.6 360 156 352 156.4 345 C156.4 341.6 156.6 338.4 157.4 337 Z');
final Path _pHyoid = _svg('M127.6 311 C129.4 308.4 134 308.4 136.4 311 C137.4 313.6 135.6 316.4 132.4 316.6 C129 316.6 126.6 313.8 127.6 311 Z');
final Path _pHighFat = _svg('M137 317 C141 315 146 316.6 148.6 316.6 C146.4 320.4 143.4 325 141.4 331 C140.4 335 139.6 339 139 342 C137.4 336 136 327 137 317 Z');

/// The bones of the neck, from the second down, and the discs between them.
final List<Path> _pSpine = [
  _svg('M180 235 C183.4 230.6 188.8 231.4 190 236.4 C191.6 246 192 254 192.6 262 C194 274 195.4 281 194.6 287 C188 290 179.4 289.4 175.8 287 C175.2 278 177.8 268 178.6 258 C179 249 178.6 241 180 235 Z'),
  _svg('M174.8 293 C180 291.4 188 291.2 193.8 292.4 C194.6 298 194.8 303 194.4 308 C188 309.6 180 309.6 174.4 308.4 C173.6 303 173.8 298 174.8 293 Z'),
  _svg('M174 314.4 C180 312.8 188 312.8 194.2 313.8 C195 319 195.2 325 194.8 330 C188 331.6 180 331.8 174 330.6 C173.2 325 173.2 319 174 314.4 Z'),
  _svg('M174.2 336.4 C180 334.8 189 334.6 195 335.6 C196 341 196.4 347 196.2 352 C189 353.8 181 354 175 353 C174 347 173.6 341 174.2 336.4 Z'),
  _svg('M175.6 358.8 C182 357.2 191 356.8 197 357.6 C198.4 363 199 369 199 374 C192 376 183 376.4 177 375.4 C175.6 369.6 175 364 175.6 358.8 Z'),
  _svg('M177.8 381.2 C184 379.4 193 379 199.6 380 C201 386 202 392 202 398 L179.6 399 C178 392 177.4 386 177.8 381.2 Z'),
];
final Path _pDiscs = _svg('M176.4 287 L194.4 287 L194 293 L175 293 Z M174.8 308 L194.4 308 L194.4 314.4 L174.4 314.4 Z '
    'M174.4 330 L194.8 330 L195 336.4 L174.6 336.4 Z M175.4 352.6 L196.2 352.6 L197 358.8 L176 358.8 Z M177.4 375 L199 375 L199.6 381 L178.2 381 Z');
final Path _pCord = _svg('M196 226 C200 240 200.6 262 200.6 288 C200.6 320 202 352 206 400 L214 400 C210.6 352 209.8 320 209.8 288 C209.8 262 210 240 208 226 Z');

/// The soft palate and the uvula, hanging and raised: the same nineteen points,
/// so that it moves by moving between them.
const List<double> _velumDown = [
  130.4, 224.4, //
  139, 224.6, 149, 228.6, 155, 237.6, //
  157.6, 243, 157.2, 250, 155, 254.2, //
  154, 257, 151, 256.8, 150.4, 253.6, //
  150.4, 249, 148.6, 245, 145.4, 241, //
  142, 236.8, 137.6, 233.6, 133, 232, //
];
const List<double> _velumUp = [
  130.4, 224.4, //
  140, 222.4, 152, 222.2, 160.4, 225.6, //
  167.4, 228.6, 170, 234.6, 166.6, 240, //
  165.4, 247, 162.2, 252.4, 159.6, 251.2, //
  158, 247.4, 157.8, 242.8, 153.6, 239.4, //
  147.6, 235, 140, 232.4, 133, 232, //
];

Path _velumPath(double raised) {
  final p = _lerpPose(_velumDown, _velumUp, raised.clamp(0.0, 1.0));
  final path = Path()
    ..moveTo(119, 228.4)
    ..cubicTo(123, 225.8, 127, 224.6, p[0], p[1]);
  for (var i = 2; i + 5 < p.length; i += 6) {
    path.cubicTo(p[i], p[i + 1], p[i + 2], p[i + 3], p[i + 4], p[i + 5]);
  }
  return path
    ..cubicTo(128, 230.4, 124, 229.6, 119, 229)
    ..close();
}

/// The soft palate's own under side, which ق and ك are said against.
Path _velumUnder(double raised) {
  final p = _lerpPose(_velumDown, _velumUp, raised.clamp(0.0, 1.0));
  return Path()
    ..moveTo(p[18], p[19])
    ..cubicTo(p[20], p[21], p[22], p[23], p[24], p[25])
    ..cubicTo(p[26], p[27], p[28], p[29], p[30], p[31]);
}

Path _epiglottisPath(double squeeze) {
  final a = 0.2 * squeeze;
  const base = Offset(148, 323);
  final c = math.cos(a), s = math.sin(a);
  Offset m(Offset p) => Offset(base.dx + (p.dx - base.dx) * c - (p.dy - base.dy) * s, base.dy + (p.dx - base.dx) * s + (p.dy - base.dy) * c);
  return _epiglottisData.build(map: m);
}

final _PathData _epiglottisData =
    _PathData.parse('M145.6 324 C148.6 314 152.6 303.4 157.8 295.8 C159.6 293.4 161.8 294.2 161.4 296.8 C159.4 305 155 315 150.6 324 C149 326 146.2 326 145.6 324 Z');

/// Lays down a part of the drawing that keeps its shape, as an image painted
/// once: [paint] draws it within [area].
typedef _KeepPart = void Function(Canvas canvas, String name, Rect area, void Function(Canvas canvas) paint);

/// Paints the plate.
class _Anatomy {
  final _Tissue c;

  /// Without one, everything is painted anew.
  final _KeepPart? part;

  /// How wide a line of one unit is drawn in the view being painted.
  final double lw;
  _Anatomy(this.c, this.lw, [this.part]);

  void _keep(Canvas canvas, String name, Rect area, void Function(Canvas canvas) paint) =>
      part == null ? paint(canvas) : part!(canvas, name, area, paint);

  final Paint _p = Paint();
  final Paint _s = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _fill(Canvas canvas, Path path, Color colour) => canvas.drawPath(
      path,
      _p
        ..shader = null
        ..maskFilter = null
        ..color = colour);

  void _shade(Canvas canvas, Path path, Offset from, Offset to, List<Color> colours, [List<double>? stops]) => canvas.drawPath(
      path,
      _p
        ..maskFilter = null
        ..color = const Color(0xFF000000)
        ..shader = ui.Gradient.linear(from, to, colours, stops ?? (colours.length == 2 ? null : [for (var i = 0; i < colours.length; i++) i / (colours.length - 1)])));

  void _line(Canvas canvas, Path path, Color colour, double width) => canvas.drawPath(
      path,
      _s
        ..maskFilter = null
        ..color = colour
        ..strokeWidth = width);

  /// A soft edge inside [path]: strokes of falling width, cut to the shape.
  void _rim(Canvas canvas, Path path, Color colour, double width, {double alpha = 0.16, int steps = 4}) {
    canvas.save();
    canvas.clipPath(path);
    for (var i = steps; i >= 1; i--) {
      _line(canvas, path, colour.withValues(alpha: alpha), width * 2 * i / steps);
    }
    canvas.restore();
  }

  // ── painted once ──────────────────────────────────────────────────────────

  void fixed(Canvas canvas) {
    for (final layer in layers) {
      layer(canvas);
    }
  }

  /// What stays put, a part at a time, each over the ones before it.
  late final List<void Function(Canvas canvas)> layers = [_skull, _neck, _nose, _throat, _palate];

  void _skull(Canvas canvas) {
    // Inside the skull.
    _shade(canvas, _pBrain, const Offset(100, 140), const Offset(210, 230), [
      Color.lerp(c.brain, c.fat, 0.35)!,
      c.brain,
    ]);
    canvas.save();
    canvas.clipPath(_pBrain);
    for (final d in const [
      'M96 156 C104 146 112 158 120 150 C128 142 134 154 142 148',
      'M112 140 C122 132 128 142 138 136 C148 130 154 144 166 138',
      'M150 160 C158 150 168 162 176 154 C184 146 190 160 200 154',
      'M168 176 C176 168 184 178 192 172 C200 166 206 178 214 172',
      'M184 196 C190 188 198 198 206 192 C212 187 218 196 226 190',
      'M160 128 C170 124 178 134 190 128',
      'M194 214 C200 206 208 214 216 208',
    ]) {
      _line(canvas, _svg(d), c.fleshDeep.withValues(alpha: 0.16), 2.4);
      _line(canvas, _svg(d), c.fleshDeep.withValues(alpha: 0.18), 0.8);
    }
    canvas.restore();
    _rim(canvas, _pBrain, c.fleshDeep, 7, alpha: 0.05);

    _bone(canvas, _pSkullBase, const Rect.fromLTWH(56, 120, 134, 112), 3.2, seed: 5);
    for (final sinus in [_pFrontalSinus, _pSphenoidSinus]) {
      _shade(canvas, sinus, sinus.getBounds().topLeft, sinus.getBounds().bottomRight, [c.cavity.withValues(alpha: 0.9), c.liningDeep]);
      _line(canvas, sinus, c.lining, 1.2);
    }

  }

  void _neck(Canvas canvas) {
    // The spine, the cord behind it and the wall in front of it.
    _shade(canvas, _pCord, const Offset(196, 300), const Offset(212, 300), [c.fat, c.bone, c.fat]);
    _line(canvas, _pCord, c.boneEdge.withValues(alpha: 0.5), 0.6);
    _fill(canvas, _pDiscs, c.disc);
    _shade(canvas, _pDiscs, const Offset(174, 300), const Offset(197, 300), [c.disc, c.disc.withValues(alpha: 0), c.cartilageEdge.withValues(alpha: 0.4)]);
    for (final (i, v) in _pSpine.indexed) {
      _bone(canvas, v, v.getBounds(), 2.0, seed: 20 + i);
    }
    _shade(canvas, _pBackWall, const Offset(164, 300), const Offset(177, 300), [c.liningDeep, c.fleshDeep, c.flesh]);
    for (var y = 214.0; y < 420; y += 5) {
      _line(canvas, Path()..moveTo(170, y)..quadraticBezierTo(172.4, y + 3, 173.6, y + 7), c.fibre.withValues(alpha: 0.16), 0.5);
    }

  }

  void _nose(Canvas canvas) {
    _shade(canvas, _pNose, const Offset(100, 180), const Offset(110, 224), [c.liningDeep, Color.lerp(c.liningDeep, c.cavity, 0.75)!]);
    _rim(canvas, _pNose, c.cavityDeep, 5, alpha: 0.10);
    for (final shelf in _pShelves) {
      final b = shelf.getBounds();
      _fill(canvas, shelf.shift(const Offset(0.4, 1.8)), c.cavityDeep.withValues(alpha: 0.35));
      _shade(canvas, shelf, b.topCenter, b.bottomCenter, [Color.lerp(c.lining, c.fat, 0.25)!, c.lining, c.liningDeep], const [0, 0.45, 1]);
      _line(canvas, shelf, c.liningDeep.withValues(alpha: 0.7), 0.5);
      canvas.save();
      canvas.clipPath(shelf);
      _line(canvas, shelf.shift(const Offset(0.6, 1.4)), Colors.white.withValues(alpha: 0.28), 0.8);
      canvas.restore();
    }
    _line(canvas, _pNose, c.lining, 1.1);
    _line(canvas, _pNose, c.liningDeep.withValues(alpha: 0.6), 0.4);

  }

  void _throat(Canvas canvas) {
    // The throat and the voice box.
    _shade(canvas, _pThroat, const Offset(156, 224), const Offset(156, 252), [c.cavityDeep.withValues(alpha: 0), c.cavityDeep]);
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(120, 318, 163, 430));
    _rim(canvas, _pThroat, c.liningDeep, 2.2, alpha: 0.13);
    canvas.restore();
    _line(canvas, _pThroatBack, c.lining, 1.3);
    _line(canvas, _pGullet, c.liningDeep, 2.6);
    _line(canvas, _pGullet, c.cavityDeep, 0.9);
    _fill(canvas, _pHighFat, c.fat);
    _rim(canvas, _pHighFat, c.flesh, 1.6, alpha: 0.2);
    _bone(canvas, _pHyoid, _pHyoid.getBounds(), 1.2, seed: 40);
    for (final k in [_pThyroid, _pCricoidFront, _pCricoidBack]) {
      _cartilage(canvas, k);
    }
    for (var y = 371.0; y < 420; y += 8.5) {
      _cartilage(canvas, Path()..addRRect(RRect.fromLTRBR(133.6, y, 137.2, y + 5.6, const Radius.circular(1.8))));
    }
    _line(canvas, _svg('M137.4 352 C137.8 362 137 380 137 420'), c.lining, 1.0);
    _line(canvas, _svg('M155.4 352 C154.6 362 154.4 380 154 420'), c.lining, 1.0);

  }

  void _palate(Canvas canvas) {
    // The hard palate, its lining, and the ridge with the front tooth's root.
    _shade(canvas, _pPalateLining, const Offset(100, 226), const Offset(100, 240), [c.lining, c.lining, c.gumDeep], const [0, 0.55, 1]);
    _bone(canvas, _pPalateBone, const Rect.fromLTWH(61, 221, 72, 17), 1.4, seed: 60);
    _shade(canvas, _pUpperRoot, const Offset(66, 236), const Offset(78, 230), [c.dentine, c.bone]);
    _line(canvas, _pUpperRoot, c.boneEdge.withValues(alpha: 0.8), 0.45);
    // The ridges on the palate behind the teeth.
    for (final (x, y) in const [(82.0, 235.6), (86.4, 233.0), (91.0, 231.2)]) {
      canvas.drawCircle(Offset(x, y), 1.1, _p..shader = null..color = c.gum);
      canvas.drawCircle(Offset(x - 0.3, y + 0.35), 0.45, _p..color = Colors.white.withValues(alpha: 0.35));
    }
    _line(canvas, _palateHard, c.gumDeep.withValues(alpha: 0.75), 0.7);
    _line(canvas, _palateHard.shift(const Offset(0, -1.1)), Colors.white.withValues(alpha: 0.22), 0.7);
    _shade(canvas, _pUpperGumFront, const Offset(64, 232), const Offset(71, 240), [c.gum, c.gumDeep]);
  }

  /// Bone: a smooth pale shell around a spongy middle.
  void _bone(Canvas canvas, Path path, Rect b, double shell, {required int seed}) {
    _shade(canvas, path, b.topLeft, b.bottomRight, [c.bone, c.marrow]);
    canvas.save();
    canvas.clipPath(path);
    final rnd = math.Random(seed);
    final n = (b.width * b.height / 7).clamp(12, 420).toInt();
    for (var i = 0; i < n; i++) {
      final at = Offset(b.left + rnd.nextDouble() * b.width, b.top + rnd.nextDouble() * b.height);
      final r = 0.3 + rnd.nextDouble() * 0.55;
      canvas.drawOval(
          Rect.fromCenter(center: at, width: r * 2.2, height: r * 1.5),
          _p
            ..shader = null
            ..color = (i.isEven ? c.boneEdge : c.bone).withValues(alpha: i.isEven ? 0.38 : 0.6));
    }
    _line(canvas, path, c.bone, shell * 1.2);
    canvas.restore();
    _line(canvas, path, c.boneEdge, 0.55);
  }

  void _cartilage(Canvas canvas, Path path) {
    final b = path.getBounds();
    _shade(canvas, path, b.centerLeft, b.centerRight, [Color.lerp(c.cartilage, Colors.white, 0.4)!, c.cartilage, c.cartilageEdge], const [0, 0.6, 1]);
    _line(canvas, path, c.cartilageEdge, 0.45);
  }

  // ── painted every frame ───────────────────────────────────────────────────

  /// The flesh of the face and neck, with the skin along its edge.
  void flesh(Canvas canvas, _Stance s) {
    final face = s.face;
    _shade(canvas, face, const Offset(48, 230), const Offset(212, 250), [c.fat, Color.lerp(c.fat, c.flesh, 0.45)!, c.flesh], const [0, 0.35, 1]);
    canvas.save();
    canvas.clipPath(face);
    // The muscles under the tongue and behind the chin.
    Offset m(Offset p) => _turn(p, s.phi * _tongueWeight(p.dx));
    for (final (data, a) in [(_underTongue, 1.0), (_underChin, 0.75)]) {
      final path = data.build(map: m);
      _shade(canvas, path, const Offset(80, 285), const Offset(132, 316), [
        c.fleshDeep.withValues(alpha: a),
        Color.lerp(c.fleshDeep, c.fibre, 0.35)!.withValues(alpha: a),
      ]);
      _line(canvas, path, c.fibre.withValues(alpha: 0.35), 0.4);
    }
    for (var i = 0; i < 4; i++) {
      final f = i / 4;
      final a = m(Offset(81, 286.6 + 5 * f)), b = m(Offset(129, 310 + 5 * f)), k = m(Offset(104, 301 + 5 * f));
      _line(canvas, Path()..moveTo(a.dx, a.dy)..quadraticBezierTo(k.dx, k.dy, b.dx, b.dy), c.fibre.withValues(alpha: 0.28), 0.45);
    }
    // Skin: a band along the edge, lit from the front.
    _line(canvas, face, c.skin.withValues(alpha: 0.35), 7.5);
    _line(canvas, face, c.skin, 4.4);
    _line(canvas, face, Color.lerp(c.skin, Colors.white, 0.35)!, 2.2);
    canvas.restore();
    _line(canvas, s.faceEdge, c.skinEdge, 0.75 * lw + 0.25);
  }

  /// The mouth's dark inside, from the lips back to the throat.
  void mouth(Canvas canvas, _Stance s) => _shade(canvas, s.mouth, const Offset(72, 236), const Offset(150, 262), [c.cavity, c.cavityDeep, c.cavityDeep], const [0, 0.7, 1]);

  void farTeeth(Canvas canvas, double lit, Color colour) {
    void teeth(Canvas canvas, double lit) {
      for (final (i, tooth) in _pFarTeeth.indexed) {
        final b = tooth.getBounds();
        _shade(canvas, tooth, b.topCenter, b.bottomCenter, [
          Color.lerp(c.enamelShade, c.cavity, 0.30)!,
          Color.lerp(c.enamel, c.cavity, 0.16)!,
          Color.lerp(c.enamelShade, c.cavity, 0.22)!,
        ], const [0, 0.55, 1]);
        if (lit > 0.01 && i >= _firstMolar) _fill(canvas, tooth, colour.withValues(alpha: 0.5 * lit));
        _line(canvas, tooth, c.cavityDeep.withValues(alpha: 0.5), 0.45);
      }
      // Their gum.
      _shade(canvas, _pFarGum, const Offset(100, 228), const Offset(100, 238), [c.gumDeep, Color.lerp(c.gumDeep, c.cavity, 0.35)!]);
    }

    lit > 0.01 ? teeth(canvas, lit) : _keep(canvas, 'far teeth', const Rect.fromLTRB(74, 226, 134, 254), (canvas) => teeth(canvas, 0));
  }

  /// The jaw's own parts: its bone, the lower front tooth and the gums.
  void jaw(Canvas canvas, _Stance s, double toothLit, Color colour) {
    final turn = s.phi == 0 ? null : _jawMatrix(s.phi);
    canvas.save();
    if (turn != null) canvas.transform(turn);
    _keep(canvas, 'far lower teeth', const Rect.fromLTRB(70, 250, 136, 284), (canvas) {
      for (final tooth in _pFarLowerTeeth) {
        final b = tooth.getBounds();
        _shade(canvas, tooth, b.topCenter, b.bottomCenter, [
          Color.lerp(c.enamelShade, c.cavity, 0.24)!,
          Color.lerp(c.enamel, c.cavity, 0.12)!,
          Color.lerp(c.enamelShade, c.cavity, 0.30)!,
        ], const [0, 0.5, 1]);
        _line(canvas, tooth, c.cavityDeep.withValues(alpha: 0.5), 0.45);
      }
      _shade(canvas, _pFarLowerGum, const Offset(100, 264), const Offset(100, 278), [c.gum, Color.lerp(c.gumDeep, c.cavity, 0.25)!]);
    });
    canvas.restore();
    // The floor of the mouth in front of it, under the tongue.
    Offset m(Offset p) => _turn(p, s.phi * _floorWeight(p.dx));
    final floor = _mouthFloor.build(map: m);
    _shade(canvas, floor, const Offset(100, 272), const Offset(112, 306), [Color.lerp(c.lining, c.fleshDeep, 0.35)!, c.fleshDeep]);
    final edge = _mouthFloorTop.build(map: m);
    canvas.save();
    canvas.clipPath(floor);
    for (final y in const [7.0, 12.0, 17.0]) {
      _line(canvas, edge.shift(Offset(-0.6, y)), c.fibre.withValues(alpha: 0.16), 1.0);
    }
    _line(canvas, edge, c.lining, 4.2);
    canvas.restore();
    _line(canvas, edge, c.gumDeep.withValues(alpha: 0.75), 0.6);
    canvas.save();
    if (turn != null) canvas.transform(turn);
    _keep(canvas, 'jaw', const Rect.fromLTRB(59, 246, 86, 300), (canvas) {
      _bone(canvas, _pJawbone, const Rect.fromLTWH(62, 267, 21, 30), 1.8, seed: 80);
      _shade(canvas, _pLowerRoot, const Offset(67, 272), const Offset(75, 276), [c.dentine, c.bone]);
      _line(canvas, _pLowerRoot, c.boneEdge.withValues(alpha: 0.8), 0.45);
      _shade(canvas, _pLowerGums, const Offset(65, 266), const Offset(78, 274), [c.gum, c.gumDeep]);
      _tooth(canvas, _pLowerCrown, _pLowerPulp, 0, colour);
    });
    if (toothLit > 0.01) _tooth(canvas, _pLowerCrown, _pLowerPulp, toothLit, colour);
    canvas.restore();
  }

  void upperTooth(Canvas canvas, double lit, Color colour) => lit > 0.01
      ? _tooth(canvas, _pUpperCrown, _pUpperPulp, lit, colour)
      : _keep(canvas, 'upper tooth', const Rect.fromLTRB(60, 230, 82, 262), (canvas) => _tooth(canvas, _pUpperCrown, _pUpperPulp, 0, colour));

  void _tooth(Canvas canvas, Path crown, Path pulp, double lit, Color colour) {
    final b = crown.getBounds();
    _shade(canvas, crown, b.centerLeft, b.centerRight, [c.enamel, c.enamel, c.enamelShade], const [0, 0.55, 1]);
    canvas.save();
    canvas.clipPath(crown);
    _line(canvas, pulp, c.dentine, 3.0);
    _line(canvas, pulp, c.gum.withValues(alpha: 0.8), 0.7);
    _line(canvas, crown, c.enamel, 2.2);
    if (lit > 0.01) _fill(canvas, crown, colour.withValues(alpha: 0.45 * lit));
    canvas.restore();
    _line(canvas, crown, Color.lerp(c.enamelShade, c.skinEdge, 0.45)!, 0.5);
  }

  void lips(Canvas canvas, _Stance s, double lit, Color colour, {bool lowerOnly = false}) {
    for (final (lip, muscle, map, isLower) in [
      (s.upperLip, _upperLipMuscle, (Offset p) => _faceUp(p, s), false),
      (s.lowerLip, _lowerLipMuscle, (Offset p) => _faceDown(p, s), true),
    ]) {
      final b = lip.getBounds();
      _shade(canvas, lip, b.centerLeft, b.centerRight, [c.lip, Color.lerp(c.lip, c.lining, 0.6)!, c.lining], const [0, 0.5, 1]);
      final m = muscle.build(map: map);
      _shade(canvas, m, m.getBounds().topLeft, m.getBounds().bottomRight, [c.fleshDeep, c.lipDeep]);
      final mb = m.getBounds();
      canvas.drawPath(
          m,
          _p
            ..color = const Color(0xFF000000)
            ..shader = ui.Gradient.radial(mb.center, mb.height * 0.5, [c.fibre.withValues(alpha: 0.45), c.fibre.withValues(alpha: 0)]));
      if (lit > 0.01 && (!lowerOnly || isLower)) _fill(canvas, lip, colour.withValues(alpha: 0.55 * lit));
      _rim(canvas, lip, c.lipDeep, 1.4, alpha: 0.14);
      // The wet shine along the front.
      canvas.save();
      canvas.clipPath(lip);
      _line(canvas, lip.shift(const Offset(1.5, 0.9)), Colors.white.withValues(alpha: 0.35), 0.7);
      canvas.restore();
      _line(canvas, lip, c.lipDeep.withValues(alpha: 0.8), 0.5);
    }
  }

  void tongue(Canvas canvas, _Stance s) {
    final body = s.body, top = s.top;
    _shade(canvas, body, const Offset(104, 238), const Offset(124, 316), [c.tongueTop, c.tongue, c.tongueDeep], const [0, 0.32, 1]);
    canvas.save();
    canvas.clipPath(body);
    // The muscle runs its whole length, from the root to the tip.
    final metric = top.computeMetrics().first;
    for (final (f, width, alpha) in const [(0.52, 1.5, 0.15), (0.70, 1.1, 0.17), (0.86, 1.6, 0.20)]) {
      _line(canvas, _tongueGrain(s.tongue, f), c.fibre.withValues(alpha: alpha), width);
    }
    _line(canvas, _tongueGrain(s.tongue, 0.61), c.tongueTop.withValues(alpha: 0.28), 0.7);
    _line(canvas, _tongueGrain(s.tongue, 0.78), c.tongueTop.withValues(alpha: 0.22), 0.6);
    // The top's own skin.
    _line(canvas, top, c.tongueTop, 5.4);
    _line(canvas, top, Color.lerp(c.tongueTop, c.lip, 0.35)!, 2.6);
    // Underneath and at the root it turns away from the light.
    for (var i = 4; i >= 1; i--) {
      _line(canvas, body.shift(const Offset(0, -1.2)), c.tongueDeep.withValues(alpha: 0.055), 2.2 * i);
    }
    // Its grain, all the points of a colour at once.
    final pale = <Offset>[], dark = <Offset>[];
    for (var i = 0; 4.0 + i * 2.3 < metric.length * 0.80; i++) {
      final t = metric.getTangentForOffset(4.0 + i * 2.3)!;
      final inward = Offset(-t.vector.dy, t.vector.dx);
      final sway = (i * 7 % 5) / 5;
      pale.add(t.position + inward * (0.8 + 0.5 * sway));
      dark.add(t.position + inward * (2.0 + 0.7 * sway) + t.vector);
    }
    canvas.drawPoints(ui.PointMode.points, pale, _s..color = Colors.white.withValues(alpha: 0.20)..strokeWidth = 0.84);
    canvas.drawPoints(ui.PointMode.points, dark, _s..color = c.lipDeep.withValues(alpha: 0.22)..strokeWidth = 0.6);
    canvas.restore();
    _line(canvas, body, c.tongueDeep.withValues(alpha: 0.85), 0.55);
    // The wet shine on the front half.
    final shine = metric.extractPath(metric.length * 0.03, metric.length * 0.42);
    canvas.save();
    canvas.clipPath(body);
    _line(canvas, shine.shift(const Offset(0.7, 1.6)), Colors.white.withValues(alpha: 0.38), 0.9);
    canvas.restore();
  }

  void softPalate(Canvas canvas, _Stance s) {
    final path = s.softPalate;
    _shade(canvas, path, const Offset(144, 224), const Offset(150, 252), [c.lining, Color.lerp(c.lining, c.flesh, 0.4)!, c.gum], const [0, 0.5, 1]);
    canvas.save();
    canvas.clipPath(path);
    final under = s.softPalateUnder;
    _line(canvas, under.shift(const Offset(1.4, -3.4)), c.fibre.withValues(alpha: 0.24), 2.0);
    _line(canvas, under.shift(const Offset(1.0, -1.3)), Colors.white.withValues(alpha: 0.3), 0.7);
    canvas.restore();
    _line(canvas, path, c.gumDeep, 0.55);
  }

  /// The epiglottis, and the vocal folds under it.
  void voiceBox(Canvas canvas, _Stance s, double lit, Color colour) {
    final e = s.epiglottis;
    _shade(canvas, e, const Offset(150, 304), const Offset(159, 310), [c.lining, Color.lerp(c.cartilage, c.lining, 0.35)!, Color.lerp(c.lining, c.gumDeep, 0.35)!], const [0, 0.5, 1]);
    _line(canvas, e, c.gumDeep, 0.5);
    // The false folds above, then the true ones: pale bands that meet.
    final high = _svg('M139.8 338.6 C145 336.6 151 336.8 156 337.6 C156 340 155.8 341.4 155.6 342.4 C150 341.4 145 341.4 139.6 342.6 Z');
    _shade(canvas, high, const Offset(148, 336), const Offset(148, 343), [c.lining, c.liningDeep]);
    final gap = 1.5 * (1 - s.folds);
    final upper = _svg('M138.8 344.6 C145 ${344.2 - gap} 151 ${344.0 - gap} 156 344 L156 ${347 - gap} C150 ${347.2 - gap} 145 ${347.4 - gap} 138.8 347.4 Z');
    final lower = _svg('M138.8 347.4 C145 ${347.4 + gap} 150 ${347.2 + gap} 156 ${347 + gap} L156 350 C151 ${350.2 + gap} 145 ${350.4 + gap} 138.8 350.2 Z');
    for (final f in [upper, lower]) {
      _shade(canvas, f, const Offset(148, 343), const Offset(148, 351), [c.fold, Color.lerp(c.fold, c.lining, 0.5)!]);
      if (lit > 0.01) _fill(canvas, f, colour.withValues(alpha: 0.5 * lit));
      _line(canvas, f, c.gumDeep.withValues(alpha: 0.7), 0.45);
    }
  }
}

final Path _pFarGum = _svg('M77 238.8 C82 234.2 90 230.8 104 229.6 C114 229 124 229.8 130 231.6 L128.6 233.6 '
    'C126 232.4 124 234.8 119.4 233.4 C116 235.4 112 235 109.2 232.8 C106 235.2 102 235.2 98.8 233.4 C96 235.6 93.4 235.4 91.6 234.4 '
    'C89 237 86.4 236.6 84.4 236.6 C82.4 239.6 79.4 239.8 77 238.8 Z');
final Path _palateHard = _svg('M73.5 240 C76 239.6 78.5 238.6 81 236.6 C86 232.6 94 229.6 106 229 C116 228.5 126 229.5 133 232');
final _PathData _underTongue = _PathData.parse('M80 284 C96 295.6 112 303.6 128.6 309 L129.6 315 C112 311 94 303.6 79.6 292.4 Z');
final _PathData _underChin = _PathData.parse('M78 293.6 C94 304.4 112 311.4 127.6 316 C126 319 124.6 319.4 123.4 318.4 C112 310.4 94 304.6 76.6 297.2 Z');

/// The air in the mouth: under the palate, down to the floor under the tongue,
/// and out between the lips.
Path _mouthPath(_Stance s) {
  final path = _svg('M64.6 251 C65 247 64.8 243 65.4 239.4 L73.5 240 C76 239.6 78.5 238.6 81 236.6 C86 232.6 94 229.6 106 229 C116 228.5 126 229.5 133 232');
  // Along the under side of the soft palate, however it hangs, then down the
  // wall of the throat.
  final v = _lerpPose(_velumDown, _velumUp, s.velum.clamp(0.0, 1.0));
  path
    ..cubicTo(v[28], v[29], v[26], v[27], v[24], v[25])
    ..cubicTo(v[22], v[23], v[20], v[21], v[18], v[19])
    ..lineTo(167.4, 257)
    ..cubicTo(167.8, 268, 168, 280, 167.7, 290)
    ..lineTo(160, 294)
    ..lineTo(150, 288);
  Offset j(double x, double y, [double w = 1]) => _turn(Offset(x, y), s.phi * w);
  for (final p in [j(139, 312, 0.3), j(128, 300, 0.7), j(110, 288), j(86, 280), j(76, 272), j(66, 266), j(66, 255.4)]) {
    path.lineTo(p.dx, p.dy);
  }
  final low = _faceDown(const Offset(56.5, 251.8), s), up = _faceUp(const Offset(56.5, 251.8), s);
  final lowIn = _faceDown(const Offset(64.6, 253.4), s), upIn = _faceUp(const Offset(64, 251.2), s);
  return path
    ..lineTo(lowIn.dx, lowIn.dy)
    ..lineTo(low.dx, low.dy)
    ..lineTo(up.dx, up.dy)
    ..lineTo(upIn.dx, upIn.dy)
    ..close();
}

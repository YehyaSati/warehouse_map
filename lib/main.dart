import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

// ============================================================
//  خريطة المخزن — تطبيق لتنظيم القطع الإلكترونية (يعمل دون إنترنت)
// ============================================================

const kAccent = Color(0xFF3E91FF);
const kArrow = Color(0xFFFF4D4D);
const kCategories = [
  'مقاومة',
  'مكثف',
  'ترانزستور',
  'دايود',
  'دارة متكاملة',
  'أخرى',
];

IconData categoryIcon(String c) {
  switch (c) {
    case 'مقاومة':
      return Icons.linear_scale;
    case 'مكثف':
      return Icons.sync_alt;
    case 'ترانزستور':
      return Icons.memory;
    case 'دايود':
      return Icons.arrow_right_alt;
    case 'دارة متكاملة':
      return Icons.developer_board;
    default:
      return Icons.category_outlined;
  }
}

// ------------------------------------------------------------
//  النماذج
// ------------------------------------------------------------
class Bin {
  String id;
  String name;
  double x; // 0..1 نسبة إلى عرض الصورة
  double y; // 0..1 نسبة إلى ارتفاع الصورة

  Bin({required this.id, required this.name, required this.x, required this.y});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'x': x, 'y': y};

  factory Bin.fromJson(Map<String, dynamic> j) => Bin(
        id: j['id'] as String,
        name: j['name'] as String,
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
      );
}

class Part {
  String id;
  String binId;
  String name;
  String category;
  String value;
  String notes;
  int qty;
  String? image; // اسم الملف داخل مجلد الصور

  Part({
    required this.id,
    required this.binId,
    required this.name,
    required this.category,
    this.value = '',
    this.notes = '',
    this.qty = 0,
    this.image,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'binId': binId,
        'name': name,
        'category': category,
        'value': value,
        'notes': notes,
        'qty': qty,
        'image': image,
      };

  factory Part.fromJson(Map<String, dynamic> j) => Part(
        id: j['id'] as String,
        binId: j['binId'] as String,
        name: j['name'] as String,
        category: (j['category'] as String?) ?? 'أخرى',
        value: (j['value'] as String?) ?? '',
        notes: (j['notes'] as String?) ?? '',
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        image: j['image'] as String?,
      );
}

// ------------------------------------------------------------
//  المخزن المحلي (ملف JSON + مجلد صور داخل التطبيق)
// ------------------------------------------------------------
class Store extends ChangeNotifier {
  late Directory dir;
  String? mapImage;
  double mapAspect = 1.5;
  bool dark = true;

  int tab = 0;
  String? focusBinId;
  int focusTick = 0;

  final List<Bin> bins = [];
  final List<Part> parts = [];

  Future<void> _saving = Future.value();

  File get _file => File('${dir.path}/data.json');

  Future<void> load() async {
    dir = await getApplicationDocumentsDirectory();
    await Directory('${dir.path}/images').create(recursive: true);
    try {
      if (await _file.exists()) {
        final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        mapImage = j['mapImage'] as String?;
        mapAspect = (j['mapAspect'] as num?)?.toDouble() ?? 1.5;
        dark = (j['dark'] as bool?) ?? true;
        bins
          ..clear()
          ..addAll((j['bins'] as List? ?? [])
              .map((e) => Bin.fromJson(Map<String, dynamic>.from(e as Map))));
        parts
          ..clear()
          ..addAll((j['parts'] as List? ?? [])
              .map((e) => Part.fromJson(Map<String, dynamic>.from(e as Map))));
      }
    } catch (_) {
      // ملف تالف: نبدأ من جديد
    }
  }

  void changed() {
    notifyListeners();
    final data = jsonEncode({
      'mapImage': mapImage,
      'mapAspect': mapAspect,
      'dark': dark,
      'bins': bins.map((b) => b.toJson()).toList(),
      'parts': parts.map((p) => p.toJson()).toList(),
    });
    _saving = _saving.then((_) => _file.writeAsString(data)).catchError((_) {});
  }

  String newId() => DateTime.now().microsecondsSinceEpoch.toString();

  // ---- الصور
  String imgPath(String name) => '${dir.path}/images/$name';

  Future<String> importImage(XFile f) async {
    final dot = f.path.lastIndexOf('.');
    final ext =
        (dot >= 0 && f.path.length - dot <= 5) ? f.path.substring(dot) : '.jpg';
    final name = '${DateTime.now().microsecondsSinceEpoch}$ext';
    await File(f.path).copy(imgPath(name));
    return name;
  }

  void deleteImage(String? name) {
    if (name == null) return;
    final f = File(imgPath(name));
    f.exists().then((e) {
      if (e) f.delete();
    });
  }

  Future<void> setMap(String name) async {
    final old = mapImage;
    final bytes = await File(imgPath(name)).readAsBytes();
    final img = await decodeImageFromList(bytes);
    mapAspect = img.width / img.height;
    mapImage = name;
    if (old != null) deleteImage(old);
    changed();
  }

  // ---- العلب والقطع
  Bin? binById(String? id) {
    for (final b in bins) {
      if (b.id == id) return b;
    }
    return null;
  }

  List<Part> partsIn(String binId) =>
      parts.where((p) => p.binId == binId).toList();

  Bin addBin(String name, double x, double y) {
    final b = Bin(id: newId(), name: name, x: x, y: y);
    bins.add(b);
    changed();
    return b;
  }

  void deleteBin(Bin b) {
    for (final p in parts.where((p) => p.binId == b.id)) {
      deleteImage(p.image);
    }
    parts.removeWhere((p) => p.binId == b.id);
    bins.remove(b);
    if (focusBinId == b.id) focusBinId = null;
    changed();
  }

  // ---- التنقل
  void setTab(int i) {
    tab = i;
    notifyListeners();
  }

  void showOnMap(String binId) {
    focusBinId = binId;
    focusTick++;
    tab = 0;
    notifyListeners();
  }

  void clearFocus() {
    if (focusBinId != null) {
      focusBinId = null;
      notifyListeners();
    }
  }

  void toggleDark() {
    dark = !dark;
    changed();
  }
}

final store = Store();

// ------------------------------------------------------------
//  أدوات مساعدة
// ------------------------------------------------------------
String norm(String s) {
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final ch = String.fromCharCode(r);
    final i = ar.indexOf(ch);
    if (i >= 0) {
      b.write(i);
      continue;
    }
    switch (ch) {
      case 'أ':
      case 'إ':
      case 'آ':
        b.write('ا');
        break;
      case 'ة':
        b.write('ه');
        break;
      case 'ى':
        b.write('ي');
        break;
      case 'ـ':
        break;
      default:
        b.write(ch);
    }
  }
  return b.toString();
}

bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color panelColor(BuildContext c) => Theme.of(c).colorScheme.surface;
Color innerColor(BuildContext c) =>
    isDark(c) ? Colors.white.withOpacity(.07) : Colors.black.withOpacity(.05);

BorderRadius groupRadius(int i, int n) {
  const big = Radius.circular(26);
  const small = Radius.circular(6);
  return BorderRadius.vertical(
    top: i == 0 ? big : small,
    bottom: i == n - 1 ? big : small,
  );
}

void snack(BuildContext c, String m) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

Future<bool> confirmDialog(BuildContext context, String title, String msg) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(msg),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد')),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> askText(BuildContext context, String title,
    {String initial = '', String? hint}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('حفظ')),
      ],
    ),
  );
}

/// يعرض اختيار (كاميرا / معرض) ويعيد اسم الملف المحفوظ داخل التطبيق
Future<String?> pickImage(BuildContext context, {double maxWidth = 1200}) async {
  final src = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('الكاميرا'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('المعرض'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (src == null) return null;
  try {
    final f = await ImagePicker()
        .pickImage(source: src, maxWidth: maxWidth, imageQuality: 85);
    if (f == null) return null;
    return await store.importImage(f);
  } catch (_) {
    if (context.mounted) snack(context, 'تعذّر الحصول على الصورة');
    return null;
  }
}

void openPartForm(BuildContext context, {Part? item, String? binId}) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => PartForm(item: item, binId: binId)),
  );
}

// ------------------------------------------------------------
//  السمة — ليلي بأسلوب Samsung One UI (أسود AMOLED + زوايا دائرية كبيرة)
// ------------------------------------------------------------
ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = dark ? Colors.black : const Color(0xFFF2F2F7);
  final card = dark ? const Color(0xFF1D1D1F) : Colors.white;
  final scheme = ColorScheme.fromSeed(seedColor: kAccent, brightness: b)
      .copyWith(primary: kAccent, surface: card);
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      indicatorColor: kAccent.withOpacity(.22),
      height: 70,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        shape: const StadiumBorder(),
      ),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      shape: StadiumBorder(),
    ),
  );
}

final lightTheme = buildTheme(Brightness.light);
final darkTheme = buildTheme(Brightness.dark);

// ------------------------------------------------------------
//  التطبيق
// ------------------------------------------------------------
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.load();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => MaterialApp(
        title: 'خريطة المخزن',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        themeMode: store.dark ? ThemeMode.dark : ThemeMode.light,
        theme: lightTheme,
        darkTheme: darkTheme,
        home: const Home(),
      ),
    );
  }
}

class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: (store.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(statusBarColor: Colors.transparent),
        child: Scaffold(
          body: IndexedStack(
            index: store.tab,
            children: const [MapPage(), PartsPage()],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: store.tab,
            onDestinationSelected: store.setTab,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'الخريطة',
              ),
              NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: 'القطع',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ThemeButton extends StatelessWidget {
  const ThemeButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => IconButton(
        tooltip: 'الوضع الليلي / النهاري',
        onPressed: store.toggleDark,
        icon: Icon(
            store.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      ),
    );
  }
}

// ------------------------------------------------------------
//  صفحة الخريطة
// ------------------------------------------------------------
class _Geom {
  final double w, h, dx, dy;
  const _Geom(this.w, this.h, this.dx, this.dy);
}

Matrix4 _matrix(double s, double tx, double ty) =>
    Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);

double _clampD(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

class MapPage extends StatefulWidget {
  const MapPage({super.key});

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> with SingleTickerProviderStateMixin {
  final ctrl = TransformationController();
  late final AnimationController anim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 550));

  Size view = Size.zero;
  bool addMode = false;
  String? movingId;
  int lastTick = 0;

  double _s0 = 1, _x0 = 0, _y0 = 0, _s1 = 1, _x1 = 0, _y1 = 0;

  @override
  void initState() {
    super.initState();
    lastTick = store.focusTick;
    anim.addListener(_onAnim);
    store.addListener(_onStore);
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    anim.dispose();
    ctrl.dispose();
    super.dispose();
  }

  void _onAnim() {
    final t = Curves.easeInOut.transform(anim.value);
    ctrl.value = _matrix(
      _s0 + (_s1 - _s0) * t,
      _x0 + (_x1 - _x0) * t,
      _y0 + (_y1 - _y0) * t,
    );
  }

  void _animateTo(double s, double tx, double ty) {
    final m = ctrl.value.storage;
    _s0 = m[0];
    _x0 = m[12];
    _y0 = m[13];
    _s1 = s;
    _x1 = tx;
    _y1 = ty;
    anim.forward(from: 0);
  }

  void _onStore() {
    if (store.focusTick != lastTick) {
      lastTick = store.focusTick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusOn(store.focusBinId);
      });
    }
  }

  _Geom _geom(Size v) {
    double w = v.width;
    double h = w / store.mapAspect;
    if (h > v.height) {
      h = v.height;
      w = h * store.mapAspect;
    }
    return _Geom(w, h, (v.width - w) / 2, (v.height - h) / 2);
  }

  void _focusOn(String? binId) {
    final b = store.binById(binId);
    if (b == null || view == Size.zero || store.mapImage == null) return;
    setState(() {
      addMode = false;
      movingId = null;
    });
    final g = _geom(view);
    const s = 3.0;
    final px = g.dx + b.x * g.w;
    final py = g.dy + b.y * g.h;
    final tx = _clampD(view.width / 2 - s * px, view.width - s * view.width, 0);
    final ty =
        _clampD(view.height / 2 - s * py, view.height - s * view.height, 0);
    _animateTo(s, tx, ty);
  }

  Future<void> _pickMap() async {
    final n = await pickImage(context, maxWidth: 2600);
    if (n == null) return;
    await store.setMap(n);
    ctrl.value = Matrix4.identity();
  }

  Future<void> _onMapTap(Offset p, _Geom g) async {
    final nx = _clampD(p.dx / g.w, 0, 1);
    final ny = _clampD(p.dy / g.h, 0, 1);
    if (movingId != null) {
      final b = store.binById(movingId);
      if (b != null) {
        b.x = nx;
        b.y = ny;
        store.changed();
      }
      setState(() => movingId = null);
    } else if (addMode) {
      setState(() => addMode = false);
      final name = await askText(context, 'اسم العلبة',
          hint: 'مثال: A1 أو مقاومات 1/4W');
      if (name != null && name.trim().isNotEmpty && mounted) {
        final b = store.addBin(name.trim(), nx, ny);
        _openBin(b);
      }
    } else {
      store.clearFocus();
    }
  }

  void _openBin(Bin b) {
    store.clearFocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => BinSheet(
        binId: b.id,
        onMove: () => setState(() => movingId = b.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final hasMap = store.mapImage != null;
        return SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(24, 20, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'خريطة المخزن',
                        style: Theme.of(context)
                            .textTheme
                            .headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const ThemeButton(),
                  ],
                ),
              ),
              if (addMode || movingId != null)
                _banner(context)
              else if (hasMap)
                _toolbar(context),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Container(
                      color: panelColor(context),
                      child: hasMap ? _map(context) : _empty(context),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolbar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          FilledButton.tonalIcon(
            onPressed: () => setState(() => addMode = true),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('إضافة علبة'),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'إعادة ضبط التكبير',
            onPressed: () => _animateTo(1, 0, 0),
            icon: const Icon(Icons.zoom_out_map),
          ),
          IconButton(
            tooltip: 'تغيير صورة المخزن',
            onPressed: _pickMap,
            icon: const Icon(Icons.image_outlined),
          ),
        ],
      ),
    );
  }

  Widget _banner(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
      decoration: BoxDecoration(
        color: kAccent.withOpacity(.16),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          const Icon(Icons.touch_app_outlined, color: kAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(movingId != null
                ? 'اضغط على الصورة لتحديد الموقع الجديد'
                : 'اضغط على الصورة لتحديد مكان العلبة'),
          ),
          TextButton(
            onPressed: () => setState(() {
              addMode = false;
              movingId = null;
            }),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_photo_alternate_outlined,
                size: 72, color: t.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text('أضف صورة لمخزنك',
                style: t.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'صوّر الرف أو الخزانة التي فيها العلب، ثم حدّد مكان كل علبة على الصورة.',
              textAlign: TextAlign.center,
              style: t.textTheme.bodyMedium
                  ?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _pickMap,
              icon: const Icon(Icons.image_outlined),
              label: const Text('اختيار صورة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _map(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      view = Size(c.maxWidth, c.maxHeight);
      final g = _geom(view);
      return InteractiveViewer(
        transformationController: ctrl,
        minScale: 1,
        maxScale: 10,
        child: SizedBox(
          width: view.width,
          height: view.height,
          child: Stack(
            children: [
              Positioned(
                left: g.dx,
                top: g.dy,
                width: g.w,
                height: g.h,
                child: GestureDetector(
                  onTapUp: (d) => _onMapTap(d.localPosition, g),
                  child: Image.file(
                    File(store.imgPath(store.mapImage!)),
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: ctrl,
                  builder: (context, _) {
                    final s = ctrl.value.getMaxScaleOnAxis();
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final b in store.bins) _marker(b, g, s),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _marker(Bin b, _Geom g, double s) {
    return Positioned(
      left: g.dx + b.x * g.w,
      top: g.dy + b.y * g.h,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.scale(
          scale: 1 / s, // يبقى حجم العلامة ثابتاً عند التكبير
          child: GestureDetector(
            onTap: () => _openBin(b),
            child: BinMarker(
              bin: b,
              count: store.partsIn(b.id).length,
              focused: store.focusBinId == b.id,
              moving: movingId == b.id,
            ),
          ),
        ),
      ),
    );
  }
}

class BinMarker extends StatelessWidget {
  final Bin bin;
  final int count;
  final bool focused;
  final bool moving;

  const BinMarker({
    super.key,
    required this.bin,
    required this.count,
    required this.focused,
    required this.moving,
  });

  @override
  Widget build(BuildContext context) {
    final color = focused ? kArrow : kAccent;
    final pill = Opacity(
      opacity: moving ? .45 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withOpacity(.93),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white, width: 1.5),
          boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inventory_2_outlined, size: 14, color: Colors.white),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                bin.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600),
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 5),
              Text('$count',
                  style: const TextStyle(color: Colors.white70, fontSize: 11)),
            ],
          ],
        ),
      ),
    );
    if (!focused) return pill;
    // السهم فوق العلبة، والفراغ أسفلها يبقي مركز العلبة على النقطة المحددة
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [const BouncingArrow(), pill, const SizedBox(height: 40)],
    );
  }
}

class BouncingArrow extends StatefulWidget {
  const BouncingArrow({super.key});

  @override
  State<BouncingArrow> createState() => _BouncingArrowState();
}

class _BouncingArrowState extends State<BouncingArrow>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 600))
    ..repeat(reverse: true);

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, 8 * c.value), child: child),
      child: const SizedBox(
        height: 40,
        child: Icon(
          Icons.arrow_downward_rounded,
          size: 40,
          color: kArrow,
          shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------
//  نافذة محتويات العلبة
// ------------------------------------------------------------
class BinSheet extends StatelessWidget {
  final String binId;
  final VoidCallback onMove;

  const BinSheet({super.key, required this.binId, required this.onMove});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final bin = store.binById(binId);
        if (bin == null) return const SizedBox.shrink();
        final items = store.partsIn(binId);
        final total = items.fold<int>(0, (a, p) => a + p.qty);
        final t = Theme.of(context);
        return ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * .78),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(24, 22, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(bin.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          Text('${items.length} صنف • $total قطعة',
                              style: t.textTheme.bodySmall?.copyWith(
                                  color: t.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'تعديل الاسم',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final n = await askText(context, 'تعديل اسم العلبة',
                            initial: bin.name);
                        if (n != null && n.trim().isNotEmpty) {
                          bin.name = n.trim();
                          store.changed();
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'نقل على الخريطة',
                      icon: const Icon(Icons.open_with),
                      onPressed: () {
                        Navigator.pop(context);
                        onMove();
                      },
                    ),
                    IconButton(
                      tooltip: 'حذف العلبة',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final msg = items.isEmpty
                            ? 'سيتم حذف العلبة "${bin.name}".'
                            : 'سيتم حذف العلبة "${bin.name}" مع ${items.length} صنف بداخلها.';
                        final ok = await confirmDialog(context, 'حذف العلبة', msg);
                        if (ok && context.mounted) {
                          store.deleteBin(bin);
                          Navigator.pop(context);
                        }
                      },
                    ),
                  ],
                ),
              ),
              Flexible(
                child: items.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text('العلبة فارغة',
                            textAlign: TextAlign.center,
                            style: t.textTheme.bodyMedium?.copyWith(
                                color: t.colorScheme.onSurfaceVariant)),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        itemCount: items.length,
                        itemBuilder: (c, i) => GroupItem(
                          index: i,
                          count: items.length,
                          color: innerColor(c),
                          child: PartTile(
                              item: items[i], showBin: false, showLocate: false),
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => openPartForm(context, binId: binId),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة قطعة'),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------
//  عناصر القوائم
// ------------------------------------------------------------
class GroupItem extends StatelessWidget {
  final int index, count;
  final Color color;
  final Widget child;

  const GroupItem({
    super.key,
    required this.index,
    required this.count,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: color,
        borderRadius: groupRadius(index, count),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class PartThumb extends StatelessWidget {
  final Part item;
  const PartThumb({super.key, required this.item});

  Widget _placeholder() => Container(
        color: kAccent.withOpacity(.15),
        child: Icon(categoryIcon(item.category), color: kAccent),
      );

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 52,
        height: 52,
        child: item.image != null
            ? Image.file(
                File(store.imgPath(item.image!)),
                fit: BoxFit.cover,
                cacheWidth: 160,
                errorBuilder: (_, __, ___) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }
}

Widget _miniButton(IconData i, VoidCallback f, {String? tip, Color? color}) {
  return IconButton(
    tooltip: tip,
    onPressed: f,
    icon: Icon(i, size: 20),
    color: color,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
  );
}

class PartTile extends StatelessWidget {
  final Part item;
  final bool showBin;
  final bool showLocate;

  const PartTile({
    super.key,
    required this.item,
    this.showBin = true,
    this.showLocate = true,
  });

  @override
  Widget build(BuildContext context) {
    final bin = store.binById(item.binId);
    final t = Theme.of(context);
    final sub = <String>[item.category, if (item.value.isNotEmpty) item.value];
    return InkWell(
      onTap: () => openPartForm(context, item: item),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
        child: Row(
          children: [
            PartThumb(item: item),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  Text(sub.join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodySmall
                          ?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  if (showBin && bin != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          const Icon(Icons.inventory_2_outlined,
                              size: 13, color: kAccent),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(bin.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.bodySmall
                                    ?.copyWith(color: kAccent)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (showLocate && bin != null)
              _miniButton(Icons.place_outlined, () => store.showOnMap(bin.id),
                  tip: 'عرض على الخريطة', color: kAccent),
            _miniButton(Icons.remove, () {
              if (item.qty > 0) {
                item.qty--;
                store.changed();
              }
            }),
            SizedBox(
              width: 28,
              child: Text(
                '${item.qty}',
                textAlign: TextAlign.center,
                style: t.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: item.qty == 0 ? kArrow : null,
                ),
              ),
            ),
            _miniButton(Icons.add, () {
              item.qty++;
              store.changed();
            }),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------
//  صفحة القطع + البحث
// ------------------------------------------------------------
class PartsPage extends StatefulWidget {
  const PartsPage({super.key});

  @override
  State<PartsPage> createState() => _PartsPageState();
}

class _PartsPageState extends State<PartsPage> {
  final q = TextEditingController();
  String cat = 'الكل';

  @override
  void dispose() {
    q.dispose();
    super.dispose();
  }

  List<Part> _filtered() {
    final tokens =
        norm(q.text).split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    final res = store.parts.where((p) {
      if (cat != 'الكل' && p.category != cat) return false;
      if (tokens.isEmpty) return true;
      final hay = norm(
          '${p.name} ${p.value} ${p.category} ${p.notes} ${store.binById(p.binId)?.name ?? ''}');
      return tokens.every(hay.contains);
    }).toList();
    res.sort((a, b) => norm(a.name).compareTo(norm(b.name)));
    return res;
  }

  void _add() {
    if (store.bins.isEmpty) {
      snack(context, 'أضف علبة على الخريطة أولاً');
      store.setTab(0);
      return;
    }
    openPartForm(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = _filtered();
        final t = Theme.of(context);
        return Scaffold(
          backgroundColor: Colors.transparent,
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('إضافة قطعة'),
          ),
          body: CustomScrollView(
            slivers: [
              const SliverAppBar.large(
                title: Text('القطع'),
                actions: [ThemeButton()],
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    controller: q,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'ابحث بالاسم أو القيمة…',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: q.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(q.clear),
                            ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final c in ['الكل', ...kCategories])
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: ChoiceChip(
                            label: Text(c),
                            selected: cat == c,
                            onSelected: (_) => setState(() => cat = c),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (list.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(40),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                              store.parts.isEmpty
                                  ? Icons.inventory_2_outlined
                                  : Icons.search_off,
                              size: 64,
                              color: t.colorScheme.onSurfaceVariant),
                          const SizedBox(height: 16),
                          Text(
                              store.parts.isEmpty
                                  ? 'لا توجد قطع بعد'
                                  : 'لا توجد نتائج',
                              style: t.textTheme.titleMedium),
                          if (store.parts.isEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              'أضف علبة على الخريطة ثم سجّل القطع بداخلها.',
                              textAlign: TextAlign.center,
                              style: t.textTheme.bodyMedium?.copyWith(
                                  color: t.colorScheme.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (c, i) => GroupItem(
                        index: i,
                        count: list.length,
                        color: panelColor(c),
                        child: PartTile(item: list[i]),
                      ),
                      childCount: list.length,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------
//  نموذج إضافة / تعديل قطعة
// ------------------------------------------------------------
class PartForm extends StatefulWidget {
  final Part? item;
  final String? binId;

  const PartForm({super.key, this.item, this.binId});

  @override
  State<PartForm> createState() => _PartFormState();
}

class _PartFormState extends State<PartForm> {
  late final nameC = TextEditingController(text: widget.item?.name ?? '');
  late final valueC = TextEditingController(text: widget.item?.value ?? '');
  late final notesC = TextEditingController(text: widget.item?.notes ?? '');
  late final qtyC = TextEditingController(text: '${widget.item?.qty ?? 1}');
  late String category = widget.item?.category ?? kCategories.first;
  late String? binId = widget.item?.binId ??
      widget.binId ??
      (store.bins.isNotEmpty ? store.bins.first.id : null);
  late String? image = widget.item?.image;
  String? newImage; // صورة التقطت في هذه الجلسة ولم تُحفظ بعد
  bool saved = false;

  @override
  void dispose() {
    if (!saved && newImage != null) store.deleteImage(newImage);
    nameC.dispose();
    valueC.dispose();
    notesC.dispose();
    qtyC.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final n = await pickImage(context, maxWidth: 1024);
    if (n == null) return;
    if (newImage != null) store.deleteImage(newImage);
    setState(() {
      newImage = n;
      image = n;
    });
  }

  void _step(int d) {
    final v = (int.tryParse(norm(qtyC.text.trim())) ?? 0) + d;
    qtyC.text = '${v < 0 ? 0 : v}';
  }

  void _save() {
    final n = nameC.text.trim();
    if (n.isEmpty) {
      snack(context, 'أدخل اسم القطعة');
      return;
    }
    if (binId == null) {
      snack(context, 'اختر العلبة');
      return;
    }
    final q = int.tryParse(norm(qtyC.text.trim())) ?? 0;
    final p = widget.item;
    if (p == null) {
      store.parts.add(Part(
        id: store.newId(),
        binId: binId!,
        name: n,
        category: category,
        value: valueC.text.trim(),
        notes: notesC.text.trim(),
        qty: q,
        image: image,
      ));
    } else {
      if (p.image != image) store.deleteImage(p.image);
      p.binId = binId!;
      p.name = n;
      p.category = category;
      p.value = valueC.text.trim();
      p.notes = notesC.text.trim();
      p.qty = q;
      p.image = image;
    }
    saved = true;
    store.changed();
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final p = widget.item!;
    final ok = await confirmDialog(context, 'حذف القطعة', 'سيتم حذف "${p.name}".');
    if (!ok || !mounted) return;
    store.deleteImage(p.image);
    store.parts.remove(p);
    store.changed();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = widget.item;
    return Scaffold(
      appBar: AppBar(
        title: Text(p == null ? 'قطعة جديدة' : 'تعديل القطعة'),
        actions: [
          if (p != null) ...[
            IconButton(
              tooltip: 'عرض على الخريطة',
              icon: const Icon(Icons.place_outlined, color: kAccent),
              onPressed: () {
                final id = p.binId;
                Navigator.of(context).popUntil((r) => r.isFirst);
                store.showOnMap(id);
              },
            ),
            IconButton(
              tooltip: 'حذف',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          GestureDetector(
            onTap: _pick,
            child: Container(
              height: 180,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: panelColor(context),
                borderRadius: BorderRadius.circular(28),
              ),
              child: image == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.add_a_photo_outlined,
                            size: 40, color: kAccent),
                        const SizedBox(height: 8),
                        Text('إضافة صورة للقطعة',
                            style: t.textTheme.bodyMedium?.copyWith(
                                color: t.colorScheme.onSurfaceVariant)),
                      ],
                    )
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(File(store.imgPath(image!)),
                            fit: BoxFit.cover),
                        PositionedDirectional(
                          top: 8,
                          end: 8,
                          child: IconButton.filledTonal(
                            onPressed: () => setState(() => image = null),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: nameC,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'اسم القطعة'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: category,
            decoration: const InputDecoration(labelText: 'التصنيف'),
            items: [
              for (final c in kCategories)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => category = v ?? category),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: valueC,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'القيمة',
              hintText: 'مثال: 10kΩ ، 100nF ، BC547',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: qtyC,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            decoration: InputDecoration(
              labelText: 'الكمية',
              prefixIcon: IconButton(
                  icon: const Icon(Icons.remove), onPressed: () => _step(-1)),
              suffixIcon: IconButton(
                  icon: const Icon(Icons.add), onPressed: () => _step(1)),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: binId,
            decoration: const InputDecoration(labelText: 'العلبة'),
            items: [
              for (final b in store.bins)
                DropdownMenuItem(value: b.id, child: Text(b.name)),
            ],
            onChanged: (v) => setState(() => binId = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: notesC,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'ملاحظات'),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('حفظ'),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'core/app_db.dart';
import 'core/constants.dart';
import 'data/student_repo.dart';
import 'features/students/students_page.dart';
import 'services/accounting_service.dart';

// تنبيه: مفتاح التشفير هنا مؤقت. المرحلة القادمة (الأمان) تشتقه من رمز دخول المستخدم.
const _tempDbKey = 'CHANGE_ME_IN_SECURITY_PHASE';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await AppDb.open(_tempDbKey);
  runApp(SchoolProApp(db: db));
}

class SchoolProApp extends StatelessWidget {
  final Database db;
  const SchoolProApp({super.key, required this.db});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'النظام المحاسبي المدرسي الذكي PRO',
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
    localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
    theme: ThemeData(useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E40AF), secondary: const Color(0xFF38BDF8)),
      textTheme: GoogleFonts.cairoTextTheme()),
    home: Home(repo: StudentRepo(db), svc: AccountingService(db)),
  );
}

class Home extends StatefulWidget {
  final StudentRepo repo; final AccountingService svc;
  const Home({super.key, required this.repo, required this.svc});
  @override State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: tab == 0 ? _Dashboard(repo: widget.repo) : StudentsPage(repo: widget.repo, svc: widget.svc),
    bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (i) => setState(() => tab = i), destinations: const [
      NavigationDestination(icon: Icon(Icons.dashboard), label: 'لوحة التحكم'),
      NavigationDestination(icon: Icon(Icons.school), label: 'الطلاب'),
    ]),
  );
}

class _Dashboard extends StatelessWidget {
  final StudentRepo repo;
  const _Dashboard({required this.repo});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('لوحة التحكم')),
    body: FutureBuilder(future: repo.summary(), builder: (c, s) {
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      final m = s.data!; num n(String k) => (m[k] as num?) ?? 0;
      return ListView(padding: const EdgeInsets.all(12), children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          _card('إجمالي الطلاب', n('total'), Colors.indigo),
          for (final e in classLabels.entries) _card(e.value, n(e.key), classColors[e.key]!),
          _card('المحصّل', n('collected'), Colors.teal), _card('المتبقي', n('remaining'), Colors.blueGrey),
          _card('المتأخرات', n('overdue'), classColors['late']!),
        ]),
      ]);
    }),
  );
  Widget _card(String t, num v, Color c) => SizedBox(width: 160, child: Card(child: Padding(
    padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t, style: const TextStyle(fontSize: 12)), const SizedBox(height: 6),
      Text(money(v), style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: c))]))));
}
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// فتح قاعدة البيانات المشفّرة وتنفيذ المخطط عند أول تشغيل.
/// ملاحظة: غير مجرَّب على جهاز بعد — منطق المخطط نفسه مُختبر عبر tools/test_core.py
class AppDb {
  static Database? _db;
  static Future<Database> open(String password) async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    _db = await openDatabase(
      p.join(dir.path, 'school_pro.db'),
      password: password,
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, _) async {
        final sql = await rootBundle.loadString('assets/schema.sql');
        final batch = db.batch();
        // يُقسَّم السكربت على الأوامر؛ التريجرات تحتوي ; داخلية لذا يُنفَّذ كل كتلة END; معاً
        for (final stmt in _split(sql)) { batch.execute(stmt); }
        await batch.commit(noResult: true);
        await _seed(db);
      },
    );
    return _db!;
  }

  /// بيانات تأسيسية فقط (دليل حسابات افتراضي + صندوق رئيسي + مدير) وليست بيانات تجريبية.
  static Future<void> _seed(Database db) async {
    const accounts = [
      ['1010', 'الصندوق الرئيسي', 'asset'], ['1100', 'ذمم الطلاب', 'asset'],
      ['3010', 'رأس المال', 'equity'], ['4010', 'إيرادات الرسوم الدراسية', 'revenue'],
      ['4020', 'إيرادات التسجيل', 'revenue'], ['4030', 'إيرادات الكتب', 'revenue'],
      ['4040', 'إيرادات النقل', 'revenue'], ['4050', 'إيرادات الأنشطة', 'revenue'],
      ['4090', 'إيرادات أخرى', 'revenue'], ['5010', 'الرواتب', 'expense'],
      ['5020', 'الإيجارات', 'expense'], ['5030', 'الكهرباء والمياه', 'expense'],
      ['5040', 'الصيانة', 'expense'], ['5050', 'القرطاسية', 'expense'],
      ['5090', 'مصروفات أخرى', 'expense'],
    ];
    for (final a in accounts) {
      await db.insert('accounts', {'code': a[0], 'name': a[1], 'type': a[2]});
    }
    final cashAcc = (await db.query('accounts', where: 'code=?', whereArgs: ['1010'])).first['id'];
    await db.insert('cashboxes', {'name': 'الصندوق الرئيسي', 'account_id': cashAcc});
    await db.insert('users', {'username': 'admin', 'full_name': 'مدير النظام', 'password_hash': 'PENDING', 'role': 'admin'});
  }

  static List<String> _split(String sql) {
    final out = <String>[]; final buf = StringBuffer(); var inTrigger = false;
    for (final line in sql.split('\n')) {
      final t = line.trim();
      if (t.startsWith('PRAGMA') || t.startsWith('--') || t.isEmpty) continue;
      if (t.toUpperCase().startsWith('CREATE TRIGGER')) inTrigger = true;
      buf.writeln(line);
      final ends = inTrigger ? t.toUpperCase().endsWith('END;') : t.endsWith(';');
      if (ends) { out.add(buf.toString()); buf.clear(); inTrigger = false; }
    }
    return out;
  }
}

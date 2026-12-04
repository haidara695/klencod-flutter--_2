import 'package:sqflite_sqlcipher/sqflite.dart';
import '../core/constants.dart';

class StudentRepo {
  final Database db;
  StudentRepo(this.db);

  Future<List<Map<String, Object?>>> list({String q = '', String? cls, String? grade}) {
    final where = <String>["s.status='active'"]; final args = <Object>[];
    if (q.isNotEmpty) { where.add('(s.name LIKE ? OR s.student_no LIKE ?)'); args..add('%$q%')..add('%$q%'); }
    if (cls != null) { where.add('c.class=?'); args.add(cls); }
    if (grade != null) { where.add('s.grade=?'); args.add(grade); }
    return db.rawQuery('''
      SELECT s.*, c.class, c.net_due, c.paid, c.remaining, c.overdue
      FROM students s JOIN v_student_classification c ON c.student_id=s.id
      WHERE ${where.join(' AND ')} ORDER BY s.name''', args);
  }

  Future<Map<String, Object?>> summary() async => (await db.rawQuery('''
    SELECT COUNT(*) total,
      SUM(class='paid') paid, SUM(class='partial') partial, SUM(class='late') late,
      SUM(class='unpaid') unpaid, SUM(class='exempt') exempt,
      COALESCE(SUM(remaining),0) remaining, COALESCE(SUM(overdue),0) overdue,
      COALESCE(SUM(paid),0) collected
    FROM v_student_classification''')).first;

  Future<List<Map<String, Object?>>> installments(int studentId) => db.rawQuery(
      'SELECT v.*, i.fee_type, i.seq FROM v_installment_status v JOIN installments i ON i.id=v.installment_id '
      'WHERE v.student_id=? ORDER BY v.due_date, v.installment_id', [studentId]);

  /// إضافة طالب مع أقساطه في معاملة واحدة. الفرق العشري يُضاف للقسط الأخير.
  Future<int> addWithInstallments({
    required String no, required String name, required String grade, String? section,
    String? guardian, String? phone, required String year,
    required double totalFee, required int count, required DateTime firstDue, int everyMonths = 1,
  }) => db.transaction((txn) async {
        final id = await txn.insert('students', {
          'student_no': no, 'name': name, 'grade': grade, 'section': section,
          'guardian_name': guardian, 'guardian_phone': phone, 'academic_year': year});
        final each = r2(totalFee / count);
        var assigned = 0.0;
        for (var k = 1; k <= count; k++) {
          final amt = k == count ? r2(totalFee - assigned) : each;
          assigned = r2(assigned + amt);
          final d = DateTime(firstDue.year, firstDue.month + (k - 1) * everyMonths, firstDue.day);
          await txn.insert('installments', {
            'student_id': id, 'academic_year': year, 'fee_type': 'tuition', 'seq': k,
            'amount': amt, 'due_date': d.toIso8601String().substring(0, 10)});
        }
        await txn.insert('audit_log', {'action': 'student.add', 'entity': 'students', 'entity_id': id, 'new_value': name});
        return id;
      });
}

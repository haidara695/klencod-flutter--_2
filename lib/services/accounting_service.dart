import 'package:sqflite_sqlcipher/sqflite.dart';
import '../core/constants.dart';

/// الطبقة الوحيدة المسموح لها بالكتابة المالية. كل عملية داخل معاملة واحدة.
/// مطابقة لمنطق tools/core_ref.py الذي اختُبر (16 اختباراً). هذا الكود لم يُجمَّع بعد.
class AccountingService {
  final Database db;
  AccountingService(this.db);

  Future<int> _next(DatabaseExecutor x, String table, String col) async {
    final r = await x.rawQuery('SELECT COALESCE(MAX($col),0)+1 AS n FROM $table');
    return r.first['n'] as int;
  }

  Future<int> _accId(DatabaseExecutor x, String code) async =>
      (await x.query('accounts', columns: ['id'], where: 'code=?', whereArgs: [code])).first['id'] as int;

  Future<int> _postEntry(DatabaseExecutor x, String date, String desc, String refType, int refId,
      List<(int, double, double)> lines, int user, {int? reversalOf}) async {
    final eid = await x.insert('journal_entries', {
      'entry_no': await _next(x, 'journal_entries', 'entry_no'), 'entry_date': date,
      'description': desc, 'ref_type': refType, 'ref_id': refId,
      'reversal_of': reversalOf, 'created_by': user,
    });
    for (final l in lines) {
      await x.insert('journal_lines', {'entry_id': eid, 'account_id': l.$1, 'debit': l.$2, 'credit': l.$3});
    }
    // الترحيل يفشل تلقائياً (Trigger) إن كان القيد غير متوازن
    await x.update('journal_entries', {'status': 'posted'}, where: 'id=?', whereArgs: [eid]);
    return eid;
  }

  Future<void> _audit(DatabaseExecutor x, int user, String action, String entity, int id, [String? v]) =>
      x.insert('audit_log', {'user_id': user, 'action': action, 'entity': entity, 'entity_id': id, 'new_value': v});

  /// اعتماد سند قبض لطالب: يوزّع المبلغ على الأقساط غير المسددة بترتيب الاستحقاق.
  Future<int> postStudentReceipt({
    required String key, required String date, required String payer, required int studentId,
    required double amount, required int cashboxId, int userId = 1, String method = 'cash',
  }) async {
    final ex = await db.query('receipts', columns: ['id'], where: 'idempotency_key=?', whereArgs: [key]);
    if (ex.isNotEmpty) return ex.first['id'] as int; // نفس الطلب لا يُنفَّذ مرتين
    return db.transaction((txn) async {
      final rid = await txn.insert('receipts', {
        'receipt_no': await _next(txn, 'receipts', 'receipt_no'), 'receipt_date': date,
        'payer_name': payer, 'student_id': studentId, 'amount': amount, 'method': method,
        'cashbox_id': cashboxId, 'idempotency_key': key, 'created_by': userId,
      });
      final open = await txn.rawQuery('''
        SELECT v.installment_id, v.remaining FROM v_installment_status v
        WHERE v.student_id=? AND v.remaining>0.004 ORDER BY v.due_date, v.installment_id''', [studentId]);
      var left = r2(amount);
      for (final r in open) {
        if (left <= 0) break;
        final take = r2(left < (r['remaining'] as num) ? left : (r['remaining'] as num).toDouble());
        if (take > 0) {
          await txn.insert('payments', {
            'receipt_id': rid, 'student_id': studentId, 'installment_id': r['installment_id'], 'amount': take});
          left = r2(left - take);
        }
      }
      if (left > 0) throw StateError('المبلغ يتجاوز المستحق على الطالب');
      final cashAcc = (await txn.query('cashboxes', where: 'id=?', whereArgs: [cashboxId])).first['account_id'] as int;
      final no = (await txn.query('receipts', where: 'id=?', whereArgs: [rid])).first['receipt_no'];
      await _postEntry(txn, date, 'سند قبض رقم $no', 'receipt', rid,
          [(cashAcc, amount, 0), (await _accId(txn, '1100'), 0, amount)], userId);
      await _audit(txn, userId, 'receipt.post', 'receipts', rid, 'amount=$amount');
      return rid;
    });
  }

  Future<int> postPaymentVoucher({
    required String key, required String date, required String beneficiary, required double amount,
    required int cashboxId, required int expenseAccountId, String? reason, int userId = 1,
    bool allowOverdraft = false,
  }) async {
    final ex = await db.query('payment_vouchers', columns: ['id'], where: 'idempotency_key=?', whereArgs: [key]);
    if (ex.isNotEmpty) return ex.first['id'] as int;
    return db.transaction((txn) async {
      final bal = (await txn.rawQuery('SELECT balance FROM v_cashbox_balance WHERE cashbox_id=?', [cashboxId]))
          .first['balance'] as num;
      if (amount > bal && !allowOverdraft) throw StateError('الرصيد غير كافٍ');
      final vno = await _next(txn, 'payment_vouchers', 'voucher_no');
      final vid = await txn.insert('payment_vouchers', {
        'voucher_no': vno, 'voucher_date': date, 'beneficiary': beneficiary, 'amount': amount, 'reason': reason,
        'expense_account_id': expenseAccountId, 'cashbox_id': cashboxId, 'idempotency_key': key, 'created_by': userId});
      final cashAcc = (await txn.query('cashboxes', where: 'id=?', whereArgs: [cashboxId])).first['account_id'] as int;
      await _postEntry(txn, date, 'سند صرف رقم $vno', 'payment_voucher', vid,
          [(expenseAccountId, amount, 0), (cashAcc, 0, amount)], userId);
      await _audit(txn, userId, 'pv.post', 'payment_vouchers', vid, 'amount=$amount');
      return vid;
    });
  }

  /// إلغاء سند قبض بقيد عكسي (لا حذف).
  Future<void> voidReceipt(int receiptId, String date, {int userId = 1}) async {
    await db.transaction((txn) async {
      final r = (await txn.query('receipts', where: 'id=?', whereArgs: [receiptId])).first;
      if (r['status'] == 'voided') throw StateError('السند ملغى مسبقاً');
      final orig = (await txn.query('journal_entries',
          where: "ref_type='receipt' AND ref_id=?", whereArgs: [receiptId])).first['id'] as int;
      final lines = await txn.query('journal_lines', where: 'entry_id=?', whereArgs: [orig]);
      await _postEntry(txn, date, 'عكس سند قبض ${r['receipt_no']}', 'receipt_void', receiptId,
          [for (final l in lines) (l['account_id'] as int, (l['credit'] as num).toDouble(), (l['debit'] as num).toDouble())],
          userId, reversalOf: orig);
      await txn.update('journal_entries', {'status': 'reversed'}, where: 'id=?', whereArgs: [orig]);
      await txn.update('receipts', {'status': 'voided'}, where: 'id=?', whereArgs: [receiptId]);
      await txn.update('payments', {'status': 'voided'}, where: 'receipt_id=?', whereArgs: [receiptId]);
      await _audit(txn, userId, 'receipt.void', 'receipts', receiptId);
    });
  }
}

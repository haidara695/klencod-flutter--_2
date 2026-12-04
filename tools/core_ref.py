"""مرجع منطق الخدمات المحاسبية (نفس المنطق المنفذ في Dart) — يُستخدم للتحقق من المخطط."""
import sqlite3

def connect(path=':memory:'):
    c = sqlite3.connect(path, isolation_level=None)
    c.execute('PRAGMA foreign_keys=ON')
    c.row_factory = sqlite3.Row
    return c

def setup(c, schema):
    c.executescript(open(schema, encoding='utf-8').read())

def seed_chart(c):
    for code, name, typ in [('1010','الصندوق الرئيسي','asset'),('1100','ذمم الطلاب','asset'),
                            ('4010','إيرادات الرسوم الدراسية','revenue'),('5010','مصروف الكهرباء والمياه','expense')]:
        c.execute('INSERT INTO accounts(code,name,type) VALUES(?,?,?)',(code,name,typ))

def acc(c, code): return c.execute('SELECT id FROM accounts WHERE code=?',(code,)).fetchone()[0]

def _next(c, table, col): return (c.execute(f'SELECT COALESCE(MAX({col}),0)+1 FROM {table}').fetchone()[0])

def _post_entry(c, date, desc, ref_type, ref_id, lines, user, reversal_of=None):
    eno = _next(c,'journal_entries','entry_no')
    cur = c.execute('INSERT INTO journal_entries(entry_no,entry_date,description,ref_type,ref_id,reversal_of,created_by) VALUES(?,?,?,?,?,?,?)',
                    (eno,date,desc,ref_type,ref_id,reversal_of,user))
    eid = cur.lastrowid
    for account, d, cr in lines:
        c.execute('INSERT INTO journal_lines(entry_id,account_id,debit,credit) VALUES(?,?,?,?)',(eid,account,d,cr))
    c.execute("UPDATE journal_entries SET status='posted' WHERE id=?",(eid,))
    return eid

def audit(c,user,action,entity,eid,new=None,old=None):
    c.execute('INSERT INTO audit_log(user_id,action,entity,entity_id,old_value,new_value) VALUES(?,?,?,?,?,?)',(user,action,entity,eid,old,new))

def post_receipt(c, *, key, date, payer, student_id, amount, cashbox_id, installment_ids, user=1, method='cash'):
    """اعتماد سند قبض: معاملة واحدة ذرية + idempotency. يوزع المبلغ على الأقساط بالترتيب."""
    ex = c.execute('SELECT id FROM receipts WHERE idempotency_key=?',(key,)).fetchone()
    if ex: return ex['id']                      # تكرار الطلب → نفس السند
    c.execute('BEGIN IMMEDIATE')
    try:
        rno = _next(c,'receipts','receipt_no')
        rid = c.execute('INSERT INTO receipts(receipt_no,receipt_date,payer_name,student_id,amount,method,cashbox_id,idempotency_key,created_by) VALUES(?,?,?,?,?,?,?,?,?)',
                        (rno,date,payer,student_id,amount,method,cashbox_id,key,user)).lastrowid
        left = round(amount,2)
        for iid in installment_ids:
            if left <= 0: break
            rem = c.execute('SELECT remaining FROM v_installment_status WHERE installment_id=?',(iid,)).fetchone()[0]
            take = round(min(rem,left),2)
            if take > 0:
                c.execute('INSERT INTO payments(receipt_id,student_id,installment_id,amount) VALUES(?,?,?,?)',(rid,student_id,iid,take))
                left = round(left-take,2)
        if left > 0: raise ValueError('المبلغ يتجاوز المستحق')
        cash_acc = c.execute('SELECT account_id FROM cashboxes WHERE id=?',(cashbox_id,)).fetchone()[0]
        _post_entry(c,date,f'سند قبض رقم {rno}','receipt',rid,[(cash_acc,amount,0),(acc(c,'1100'),0,amount)],user)
        audit(c,user,'receipt.post','receipts',rid,new=f'amount={amount}')
        c.execute('COMMIT')
        return rid
    except Exception:
        c.execute('ROLLBACK'); raise

def post_payment_voucher(c, *, key, date, beneficiary, amount, cashbox_id, expense_acc, user=1, allow_overdraft=False):
    ex = c.execute('SELECT id FROM payment_vouchers WHERE idempotency_key=?',(key,)).fetchone()
    if ex: return ex['id']
    c.execute('BEGIN IMMEDIATE')
    try:
        bal = c.execute('SELECT balance FROM v_cashbox_balance WHERE cashbox_id=?',(cashbox_id,)).fetchone()[0]
        if amount > bal and not allow_overdraft: raise ValueError('الرصيد غير كافٍ')
        vno = _next(c,'payment_vouchers','voucher_no')
        vid = c.execute('INSERT INTO payment_vouchers(voucher_no,voucher_date,beneficiary,amount,expense_account_id,cashbox_id,idempotency_key,created_by) VALUES(?,?,?,?,?,?,?,?)',
                        (vno,date,beneficiary,amount,expense_acc,cashbox_id,key,user)).lastrowid
        cash_acc = c.execute('SELECT account_id FROM cashboxes WHERE id=?',(cashbox_id,)).fetchone()[0]
        _post_entry(c,date,f'سند صرف رقم {vno}','payment_voucher',vid,[(expense_acc,amount,0),(cash_acc,0,amount)],user)
        audit(c,user,'pv.post','payment_vouchers',vid,new=f'amount={amount}')
        c.execute('COMMIT'); return vid
    except Exception:
        c.execute('ROLLBACK'); raise

def void_receipt(c, receipt_id, date, user=1):
    c.execute('BEGIN IMMEDIATE')
    try:
        r = c.execute('SELECT * FROM receipts WHERE id=?',(receipt_id,)).fetchone()
        if r['status']=='voided': raise ValueError('السند ملغى مسبقاً')
        orig = c.execute("SELECT id FROM journal_entries WHERE ref_type='receipt' AND ref_id=?",(receipt_id,)).fetchone()[0]
        lines = c.execute('SELECT account_id,debit,credit FROM journal_lines WHERE entry_id=?',(orig,)).fetchall()
        _post_entry(c,date,f'عكس سند قبض {r["receipt_no"]}','receipt_void',receipt_id,[(l[0],l[2],l[1]) for l in lines],user,reversal_of=orig)
        c.execute("UPDATE journal_entries SET status='reversed' WHERE id=?",(orig,))
        c.execute("UPDATE receipts SET status='voided' WHERE id=?",(receipt_id,))
        c.execute("UPDATE payments SET status='voided' WHERE receipt_id=?",(receipt_id,))
        audit(c,user,'receipt.void','receipts',receipt_id)
        c.execute('COMMIT')
    except Exception:
        c.execute('ROLLBACK'); raise

def generate_alerts(c, today, days=(7,3,0)):
    """يولّد التنبيهات مرة واحدة لكل (قسط، مرحلة) ويغلق ما تمت تسويته."""
    from datetime import date, timedelta
    t = date.fromisoformat(today)
    rows = c.execute('SELECT * FROM v_installment_status').fetchall()
    for r in rows:
        due = date.fromisoformat(r['due_date']); rem = r['remaining']
        if rem <= 0.004: continue
        diff = (due - t).days
        stage = None
        if diff in days: stage = f'before_{diff}'
        elif diff < 0:
            late = -diff
            stage = 'late_30' if late>=30 else 'late_15' if late>=15 else 'late_7' if late>=7 else 'late_1'
        if stage:
            c.execute('INSERT OR IGNORE INTO alerts(alert_key,student_id,installment_id,stage) VALUES(?,?,?,?)',
                      (f"{r['student_id']}_{r['installment_id']}_{stage}",r['student_id'],r['installment_id'],stage))
    c.execute("""UPDATE alerts SET status='settled', closed_at=datetime('now') WHERE status='open' AND
                 installment_id IN (SELECT installment_id FROM v_installment_status WHERE remaining<=0.004)""")

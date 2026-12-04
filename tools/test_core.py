import sys; sys.path.insert(0,'tools')
from core_ref import *
results=[]
def t(name):
    def deco(f):
        c=connect(); setup(c,'assets/schema.sql'); seed_chart(c)
        c.execute("INSERT INTO users(username,full_name,password_hash,role) VALUES('a','مدير','x','admin')")
        c.execute("INSERT INTO cashboxes(name,account_id,opening_balance) VALUES('الرئيسي',?,0)",(acc(c,'1010'),))
        c.execute("INSERT INTO students(student_no,name,grade,academic_year) VALUES('S1','أحمد','الأول','2026-2027')")
        c.execute("INSERT INTO students(student_no,name,grade,academic_year) VALUES('S2','سالم','الأول','2026-2027')")
        for sid in (1,2):
            c.execute("INSERT INTO installments(student_id,academic_year,fee_type,seq,amount,due_date) VALUES(?,?,?,?,?,?)",(sid,'2026-2027','tuition',1,1000,'2026-10-01'))
            c.execute("INSERT INTO installments(student_id,academic_year,fee_type,seq,amount,due_date) VALUES(?,?,?,?,?,?)",(sid,'2026-2027','tuition',2,1000,'2027-02-01'))
        c.execute("INSERT INTO settings VALUES('today','2026-09-01')")
        try: f(c); results.append((name,True,''))
        except Exception as e: results.append((name,False,repr(e)))
    return deco
def cls(c,sid): return c.execute('SELECT class FROM v_student_classification WHERE student_id=?',(sid,)).fetchone()[0]
def raises(fn):
    try: fn()
    except Exception: return True
    return False
def rc(c,key,amt,sid=1,ins=(1,2)): return post_receipt(c,key=key,date='2026-09-01',payer='ولي أمر',student_id=sid,amount=amt,cashbox_id=1,installment_ids=list(ins))

@t('تصنيف: غير مسدد قبل أي دفع')
def _(c): assert cls(c,1)=='unpaid'
@t('دفعة جزئية قبل الاستحقاق → مسدد جزئياً')
def _(c): rc(c,'k1',500); assert cls(c,1)=='partial'
@t('حلول الاستحقاق بلا سداد → متأخر (رغم قسط مستقبلي)')
def _(c): c.execute("UPDATE settings SET value='2026-10-05'"); assert cls(c,1)=='late'
@t('سداد القسط المتأخر فقط → يعود جزئياً')
def _(c):
    c.execute("UPDATE settings SET value='2026-10-05'"); rc(c,'k',1000); assert cls(c,1)=='partial'
@t('سداد كامل → مسدد بالكامل')
def _(c): rc(c,'k',2000); assert cls(c,1)=='paid'
@t('إعفاء كلي → معفى')
def _(c):
    c.execute('UPDATE installments SET discount=amount WHERE student_id=2'); assert cls(c,2)=='exempt'
@t('إعفاء جزئي → يُحسب المتبقي بعده')
def _(c):
    c.execute('UPDATE installments SET discount=500 WHERE student_id=1'); rc(c,'k',1000); assert cls(c,1)=='paid'
@t('سند القبض: قيد متوازن + الصندوق + ميزان المراجعة')
def _(c):
    rc(c,'k',700)
    assert c.execute('SELECT balance FROM v_cashbox_balance').fetchone()[0]==700
    tb=c.execute('SELECT SUM(debit),SUM(credit) FROM v_trial_balance').fetchone(); assert tb[0]==tb[1]==700
@t('منع تكرار الدفعة (idempotency)')
def _(c):
    a=rc(c,'same',300); b=rc(c,'same',300); assert a==b
    assert c.execute('SELECT COUNT(*) FROM receipts').fetchone()[0]==1
    assert c.execute('SELECT balance FROM v_cashbox_balance').fetchone()[0]==300
@t('رفض دفعة تتجاوز المستحق + تراجع كامل (ذرية)')
def _(c):
    assert raises(lambda: rc(c,'k',2500))
    assert c.execute('SELECT COUNT(*) FROM receipts').fetchone()[0]==0
    assert c.execute('SELECT COUNT(*) FROM journal_entries').fetchone()[0]==0
@t('رفض ترحيل قيد غير متوازن')
def _(c):
    c.execute("INSERT INTO journal_entries(entry_no,entry_date,description) VALUES(99,'2026-09-01','x')")
    c.execute('INSERT INTO journal_lines(entry_id,account_id,debit,credit) VALUES(1,1,100,0)')
    c.execute('INSERT INTO journal_lines(entry_id,account_id,debit,credit) VALUES(1,2,0,90)')
    assert raises(lambda: c.execute("UPDATE journal_entries SET status='posted' WHERE id=1"))
@t('منع حذف/تعديل القيود والسندات المعتمدة وسجل التدقيق')
def _(c):
    rc(c,'k',100)
    for q in ['DELETE FROM receipts','DELETE FROM payments','DELETE FROM journal_entries','DELETE FROM journal_lines',
              'UPDATE journal_lines SET debit=1','DELETE FROM audit_log','UPDATE audit_log SET action=1',
              "UPDATE journal_entries SET description='x'"]:
        assert raises(lambda q=q: c.execute(q)), q
@t('سند صرف يخفض الصندوق + منع تجاوز الرصيد')
def _(c):
    rc(c,'k',1000)
    post_payment_voucher(c,key='p1',date='2026-09-02',beneficiary='شركة الكهرباء',amount=400,cashbox_id=1,expense_acc=acc(c,'5010'))
    assert c.execute('SELECT balance FROM v_cashbox_balance').fetchone()[0]==600
    assert raises(lambda: post_payment_voucher(c,key='p2',date='2026-09-02',beneficiary='x',amount=9999,cashbox_id=1,expense_acc=acc(c,'5010')))
@t('إلغاء سند: قيد عكسي + رجوع التصنيف والصندوق')
def _(c):
    rid=rc(c,'k',2000); assert cls(c,1)=='paid'
    void_receipt(c,rid,'2026-09-03'); assert cls(c,1)=='unpaid'
    assert c.execute('SELECT balance FROM v_cashbox_balance').fetchone()[0]==0
    assert c.execute('SELECT COUNT(*) FROM journal_entries').fetchone()[0]==2
    assert raises(lambda: void_receipt(c,rid,'2026-09-03'))
@t('تنبيه عند الاستحقاق، بلا تكرار، ويُغلق عند التسوية')
def _(c):
    c.execute("UPDATE settings SET value='2026-10-05'")
    generate_alerts(c,'2026-10-05'); generate_alerts(c,'2026-10-05')
    n=c.execute("SELECT COUNT(*) FROM alerts WHERE status='open' AND student_id=1").fetchone()[0]; assert n==1
    rc(c,'k',1000); generate_alerts(c,'2026-10-05')
    assert c.execute("SELECT COUNT(*) FROM alerts WHERE status='open' AND student_id=1").fetchone()[0]==0
@t('تنبيه قبل الاستحقاق بـ 7 أيام')
def _(c):
    generate_alerts(c,'2026-09-24'); assert c.execute("SELECT stage FROM alerts WHERE student_id=1").fetchone()[0]=='before_7'

ok=sum(r[1] for r in results)
for n,p,e in results: print(('✅' if p else '❌'),n,e)
print(f'\n{ok}/{len(results)} passed')

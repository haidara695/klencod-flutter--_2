PRAGMA foreign_keys = ON;

CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);

CREATE TABLE users (
  id INTEGER PRIMARY KEY, username TEXT UNIQUE NOT NULL, full_name TEXT NOT NULL,
  password_hash TEXT NOT NULL, role TEXT NOT NULL CHECK (role IN
  ('admin','principal','accountant','cashier','collector','viewer')),
  is_active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE accounts (
  id INTEGER PRIMARY KEY, code TEXT UNIQUE NOT NULL, name TEXT NOT NULL,
  type TEXT NOT NULL CHECK (type IN ('asset','liability','equity','revenue','expense')),
  parent_id INTEGER REFERENCES accounts(id), is_active INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE cashboxes (
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, currency TEXT NOT NULL DEFAULT 'YER',
  account_id INTEGER NOT NULL REFERENCES accounts(id), opening_balance REAL NOT NULL DEFAULT 0,
  responsible_user_id INTEGER REFERENCES users(id)
);

CREATE TABLE students (
  id INTEGER PRIMARY KEY, student_no TEXT UNIQUE NOT NULL, name TEXT NOT NULL,
  grade TEXT NOT NULL, section TEXT, guardian_name TEXT, guardian_phone TEXT,
  academic_year TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','archived')), notes TEXT
);

CREATE TABLE installments (
  id INTEGER PRIMARY KEY, student_id INTEGER NOT NULL REFERENCES students(id),
  academic_year TEXT NOT NULL, fee_type TEXT NOT NULL, seq INTEGER NOT NULL DEFAULT 1,
  amount REAL NOT NULL CHECK (amount >= 0),
  discount REAL NOT NULL DEFAULT 0 CHECK (discount >= 0 AND discount <= amount),
  due_date TEXT NOT NULL
);

CREATE TABLE journal_entries (
  id INTEGER PRIMARY KEY, entry_no INTEGER UNIQUE, entry_date TEXT NOT NULL,
  description TEXT NOT NULL, ref_type TEXT, ref_id INTEGER,
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','posted','reversed')),
  reversal_of INTEGER REFERENCES journal_entries(id),
  created_by INTEGER REFERENCES users(id), created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
-- منع تكرار القيد لنفس المرجع
CREATE UNIQUE INDEX ux_entry_ref ON journal_entries(ref_type, ref_id) WHERE ref_type IS NOT NULL AND reversal_of IS NULL;

CREATE TABLE journal_lines (
  id INTEGER PRIMARY KEY, entry_id INTEGER NOT NULL REFERENCES journal_entries(id),
  account_id INTEGER NOT NULL REFERENCES accounts(id),
  debit REAL NOT NULL DEFAULT 0 CHECK (debit >= 0), credit REAL NOT NULL DEFAULT 0 CHECK (credit >= 0),
  memo TEXT, CHECK ((debit = 0) <> (credit = 0))
);

CREATE TABLE receipts (
  id INTEGER PRIMARY KEY, receipt_no INTEGER UNIQUE NOT NULL, receipt_date TEXT NOT NULL,
  payer_name TEXT NOT NULL, student_id INTEGER REFERENCES students(id),
  amount REAL NOT NULL CHECK (amount > 0), reason TEXT, method TEXT NOT NULL DEFAULT 'cash',
  cashbox_id INTEGER NOT NULL REFERENCES cashboxes(id),
  status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','voided')),
  idempotency_key TEXT UNIQUE NOT NULL, created_by INTEGER REFERENCES users(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE payments (
  id INTEGER PRIMARY KEY, receipt_id INTEGER NOT NULL REFERENCES receipts(id),
  student_id INTEGER NOT NULL REFERENCES students(id),
  installment_id INTEGER NOT NULL REFERENCES installments(id),
  amount REAL NOT NULL CHECK (amount > 0),
  status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','voided'))
);

CREATE TABLE payment_vouchers (
  id INTEGER PRIMARY KEY, voucher_no INTEGER UNIQUE NOT NULL, voucher_date TEXT NOT NULL,
  beneficiary TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), reason TEXT,
  expense_account_id INTEGER NOT NULL REFERENCES accounts(id),
  cashbox_id INTEGER NOT NULL REFERENCES cashboxes(id),
  status TEXT NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','voided')),
  idempotency_key TEXT UNIQUE NOT NULL, created_by INTEGER REFERENCES users(id),
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE alerts (
  id INTEGER PRIMARY KEY, alert_key TEXT UNIQUE NOT NULL, student_id INTEGER NOT NULL REFERENCES students(id),
  installment_id INTEGER REFERENCES installments(id), stage TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','handled','settled')),
  created_at TEXT NOT NULL DEFAULT (datetime('now')), closed_at TEXT
);

CREATE TABLE audit_log (
  id INTEGER PRIMARY KEY, at TEXT NOT NULL DEFAULT (datetime('now')), user_id INTEGER,
  action TEXT NOT NULL, entity TEXT NOT NULL, entity_id INTEGER, old_value TEXT, new_value TEXT, ref TEXT
);

-- ===== حماية السلامة المحاسبية =====
CREATE TRIGGER no_del_entries BEFORE DELETE ON journal_entries BEGIN SELECT RAISE(ABORT,'حذف القيود ممنوع'); END;
CREATE TRIGGER no_del_lines   BEFORE DELETE ON journal_lines   BEGIN SELECT RAISE(ABORT,'حذف تفاصيل القيود ممنوع'); END;
CREATE TRIGGER no_upd_lines   BEFORE UPDATE ON journal_lines   BEGIN SELECT RAISE(ABORT,'تعديل تفاصيل القيود ممنوع'); END;
CREATE TRIGGER no_del_receipts BEFORE DELETE ON receipts BEGIN SELECT RAISE(ABORT,'حذف السندات ممنوع'); END;
CREATE TRIGGER no_del_payments BEFORE DELETE ON payments BEGIN SELECT RAISE(ABORT,'حذف الدفعات ممنوع'); END;
CREATE TRIGGER no_del_pv BEFORE DELETE ON payment_vouchers BEGIN SELECT RAISE(ABORT,'حذف السندات ممنوع'); END;
CREATE TRIGGER no_del_audit BEFORE DELETE ON audit_log BEGIN SELECT RAISE(ABORT,'سجل التدقيق لا يُحذف'); END;
CREATE TRIGGER no_upd_audit BEFORE UPDATE ON audit_log BEGIN SELECT RAISE(ABORT,'سجل التدقيق لا يُعدَّل'); END;

CREATE TRIGGER lines_only_draft BEFORE INSERT ON journal_lines
WHEN (SELECT status FROM journal_entries WHERE id = NEW.entry_id) <> 'draft'
BEGIN SELECT RAISE(ABORT,'لا يمكن إضافة بنود لقيد مرحّل'); END;

CREATE TRIGGER post_requires_balance BEFORE UPDATE OF status ON journal_entries
WHEN NEW.status = 'posted' AND OLD.status = 'draft'
BEGIN
  SELECT RAISE(ABORT,'قيد بلا بنود') WHERE (SELECT COUNT(*) FROM journal_lines WHERE entry_id = OLD.id) < 2;
  SELECT RAISE(ABORT,'قيد غير متوازن') WHERE
    ROUND((SELECT SUM(debit) FROM journal_lines WHERE entry_id = OLD.id),2) <>
    ROUND((SELECT SUM(credit) FROM journal_lines WHERE entry_id = OLD.id),2);
END;

CREATE TRIGGER entry_immutable BEFORE UPDATE ON journal_entries
WHEN OLD.status <> 'draft' AND NOT (OLD.status='posted' AND NEW.status='reversed' AND
     NEW.entry_date IS OLD.entry_date AND NEW.description IS OLD.description)
BEGIN SELECT RAISE(ABORT,'القيد المرحّل غير قابل للتعديل'); END;

-- منع تجاوز الدفعة للمتبقي على القسط
CREATE TRIGGER pay_not_over BEFORE INSERT ON payments
WHEN NEW.amount > ROUND(
  (SELECT amount - discount FROM installments WHERE id = NEW.installment_id) -
  COALESCE((SELECT SUM(amount) FROM payments WHERE installment_id = NEW.installment_id AND status='posted'),0),2)
BEGIN SELECT RAISE(ABORT,'الدفعة تتجاوز المتبقي على القسط'); END;

-- ===== عروض: حالة القسط وتصنيف الطالب =====
CREATE VIEW v_installment_status AS
SELECT i.id AS installment_id, i.student_id, i.due_date, (i.amount - i.discount) AS net,
  COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.installment_id=i.id AND p.status='posted'),0) AS paid,
  (i.amount - i.discount) - COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.installment_id=i.id AND p.status='posted'),0) AS remaining,
  i.discount, i.amount AS gross
FROM installments i;

CREATE VIEW v_student_classification AS
SELECT s.id AS student_id, s.name,
  COALESCE(SUM(v.gross),0) AS gross, COALESCE(SUM(v.discount),0) AS discounts,
  COALESCE(SUM(v.net),0) AS net_due, COALESCE(SUM(v.paid),0) AS paid,
  COALESCE(SUM(v.remaining),0) AS remaining,
  COALESCE(SUM(CASE WHEN v.remaining > 0.004 AND v.due_date < (SELECT COALESCE((SELECT value FROM settings WHERE key='today'), date('now'))) THEN v.remaining END),0) AS overdue,
  CASE
    WHEN COUNT(v.installment_id)=0 THEN 'unpaid'
    WHEN SUM(v.gross)>0 AND SUM(v.net)=0 THEN 'exempt'
    WHEN SUM(v.remaining) <= 0.004 THEN 'paid'
    WHEN SUM(CASE WHEN v.remaining > 0.004 AND v.due_date < (SELECT COALESCE((SELECT value FROM settings WHERE key='today'), date('now'))) THEN 1 ELSE 0 END) > 0 THEN 'late'
    WHEN SUM(v.paid) <= 0 THEN 'unpaid'
    ELSE 'partial'
  END AS class
FROM students s LEFT JOIN v_installment_status v ON v.student_id = s.id
GROUP BY s.id;

CREATE VIEW v_cashbox_balance AS
SELECT c.id AS cashbox_id, c.name, c.opening_balance +
  COALESCE((SELECT SUM(l.debit - l.credit) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id
            WHERE l.account_id = c.account_id AND e.status IN ('posted','reversed')),0) AS balance
FROM cashboxes c;

CREATE VIEW v_trial_balance AS
SELECT a.code, a.name, a.type, COALESCE(SUM(CASE WHEN e.id IS NOT NULL THEN l.debit END),0) AS debit, COALESCE(SUM(CASE WHEN e.id IS NOT NULL THEN l.credit END),0) AS credit
FROM accounts a LEFT JOIN journal_lines l ON l.account_id=a.id
LEFT JOIN journal_entries e ON e.id=l.entry_id AND e.status IN ('posted','reversed')
GROUP BY a.id;

import 'package:flutter/material.dart';
import '../../core/constants.dart';
import '../../data/student_repo.dart';
import '../../services/accounting_service.dart';

class StudentDetailPage extends StatefulWidget {
  final int studentId; final String name; final StudentRepo repo; final AccountingService svc;
  const StudentDetailPage({super.key, required this.studentId, required this.name, required this.repo, required this.svc});
  @override State<StudentDetailPage> createState() => _S();
}

class _S extends State<StudentDetailPage> {
  late Future<List<Map<String, Object?>>> f = widget.repo.installments(widget.studentId);
  // مفتاح منع التكرار يُولَّد لكل محاولة دفع ويُعاد استخدامه عند الضغط المزدوج
  String? _pendingKey;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.name)),
    floatingActionButton: FloatingActionButton.extended(onPressed: _pay, icon: const Icon(Icons.payments), label: const Text('تسجيل دفعة')),
    body: FutureBuilder(future: f, builder: (c, s) {
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      return ListView(padding: const EdgeInsets.all(12), children: [
        for (final r in s.data!) Card(child: ListTile(
          title: Text('القسط ${r['seq']} • استحقاق ${r['due_date']}'),
          subtitle: Text('المطلوب ${money(r['net'] as num)}  |  المدفوع ${money(r['paid'] as num)}'),
          trailing: Text('المتبقي\n${money(r['remaining'] as num)}', textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.bold,
                color: (r['remaining'] as num) > 0.004 ? classColors['late'] : classColors['paid'])))),
      ]);
    }),
  );

  Future<void> _pay() async {
    final amt = TextEditingController(); final payer = TextEditingController(text: 'ولي الأمر');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('سند قبض'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: payer, decoration: const InputDecoration(labelText: 'اسم الدافع')),
        TextField(controller: amt, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد'))]));
    if (ok != true) return;
    final v = double.tryParse(amt.text);
    if (v == null || v <= 0) return;
    _pendingKey ??= 'rcpt-${widget.studentId}-${DateTime.now().microsecondsSinceEpoch}';
    try {
      await widget.svc.postStudentReceipt(key: _pendingKey!, date: today(), payer: payer.text,
          studentId: widget.studentId, amount: v, cashboxId: 1);
      _pendingKey = null;
      setState(() => f = widget.repo.installments(widget.studentId));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('رُفضت العملية: $e')));
    }
  }
}

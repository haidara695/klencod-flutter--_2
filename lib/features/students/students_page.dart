import 'package:flutter/material.dart';
import '../../core/constants.dart';
import '../../data/student_repo.dart';
import '../../services/accounting_service.dart';
import 'student_detail_page.dart';

class StudentsPage extends StatefulWidget {
  final StudentRepo repo; final AccountingService svc;
  const StudentsPage({super.key, required this.repo, required this.svc});
  @override State<StudentsPage> createState() => _StudentsPageState();
}

class _StudentsPageState extends State<StudentsPage> {
  String q = ''; String? cls; late Future<List<Map<String, Object?>>> f;
  @override void initState() { super.initState(); _load(); }
  void _load() => f = widget.repo.list(q: q, cls: cls);
  void _refresh() => setState(_load);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('الطلاب')),
    floatingActionButton: FloatingActionButton.extended(
        onPressed: _add, icon: const Icon(Icons.person_add), label: const Text('طالب جديد')),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: TextField(
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'بحث بالاسم أو الرقم', border: OutlineInputBorder()),
        onChanged: (v) { q = v; _refresh(); })),
      SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
        Padding(padding: const EdgeInsets.all(4), child: ChoiceChip(label: const Text('الكل'), selected: cls == null, onSelected: (_) { cls = null; _refresh(); })),
        for (final e in classLabels.entries) Padding(padding: const EdgeInsets.all(4), child: ChoiceChip(
          avatar: CircleAvatar(backgroundColor: classColors[e.key], radius: 6),
          label: Text(e.value), selected: cls == e.key, onSelected: (_) { cls = e.key; _refresh(); })),
      ])),
      Expanded(child: FutureBuilder(future: f, builder: (c, s) {
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final rows = s.data!;
        if (rows.isEmpty) return const Center(child: Text('لا يوجد طلاب'));
        return ListView.separated(itemCount: rows.length, separatorBuilder: (_, __) => const Divider(height: 1), itemBuilder: (c, i) {
          final r = rows[i]; final k = r['class'] as String;
          return ListTile(
            leading: CircleAvatar(backgroundColor: classColors[k], radius: 8),
            title: Text('${r['name']}'), subtitle: Text('${r['student_no']} • ${r['grade']} • ${classLabels[k]}'),
            trailing: Text('المتبقي\n${money(r['remaining'] as num)}', textAlign: TextAlign.center),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                  StudentDetailPage(studentId: r['id'] as int, name: '${r['name']}', repo: widget.repo, svc: widget.svc)));
              _refresh();
            });
        });
      })),
    ]),
  );

  Future<void> _add() async {
    final c = {for (final k in ['no', 'name', 'grade', 'section', 'guardian', 'phone', 'year', 'fee', 'count']) k: TextEditingController()};
    c['count']!.text = '3'; c['year']!.text = '2026-2027';
    DateTime due = DateTime.now().add(const Duration(days: 30));
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: const Text('إضافة طالب'),
      content: SingleChildScrollView(child: Column(children: [
        for (final e in {'no': 'رقم الطالب', 'name': 'الاسم', 'grade': 'الصف', 'section': 'الشعبة', 'guardian': 'ولي الأمر',
          'phone': 'هاتف ولي الأمر', 'year': 'السنة الدراسية', 'fee': 'إجمالي الرسوم', 'count': 'عدد الأقساط'}.entries)
          TextField(controller: c[e.key], decoration: InputDecoration(labelText: e.value),
              keyboardType: ['fee', 'count', 'phone'].contains(e.key) ? TextInputType.number : null),
        ListTile(contentPadding: EdgeInsets.zero, title: Text('أول استحقاق: ${due.toIso8601String().substring(0, 10)}'),
          trailing: const Icon(Icons.calendar_month), onTap: () async {
            final d = await showDatePicker(context: ctx, initialDate: due, firstDate: DateTime(2020), lastDate: DateTime(2100));
            if (d != null) set(() => due = d);
          }),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))])));
    if (ok != true) return;
    try {
      final fee = double.tryParse(c['fee']!.text) ?? 0, n = int.tryParse(c['count']!.text) ?? 0;
      if (c['no']!.text.isEmpty || c['name']!.text.isEmpty || fee <= 0 || n < 1) throw 'بيانات ناقصة أو غير صحيحة';
      await widget.repo.addWithInstallments(no: c['no']!.text, name: c['name']!.text, grade: c['grade']!.text,
        section: c['section']!.text, guardian: c['guardian']!.text, phone: c['phone']!.text, year: c['year']!.text,
        totalFee: fee, count: n, firstDue: due);
      _refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الحفظ: $e')));
    }
  }
}

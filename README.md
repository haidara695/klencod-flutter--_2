# النظام المحاسبي المدرسي الذكي PRO (أوفلاين)
- assets/schema.sql : المخطط + التريجرات + العروض (مُختبر)
- tools/core_ref.py : مرجع منطق الخدمات (اعتماد سند، صرف، عكس، تنبيهات)
- tools/test_core.py: 16 اختبار — شغّله: python3 tools/test_core.py
- lib/ : هيكل Flutter (غير مُجمَّع بعد، لأن بيئتي لا تحتوي Flutter SDK)

## المرحلة 2 (Dart) — غير مُجمَّعة بعد
- lib/services/accounting_service.dart : القبض/الصرف/العكس (نفس منطق core_ref.py)
- lib/data/student_repo.dart : الطلاب والأقساط والملخص
- lib/features/students/ : قائمة الطلاب بالتصنيف الملوّن + ملف الطالب + تسجيل دفعة
- التشغيل: flutter pub get && flutter run  (أرسل لي أي أخطاء تجميع لأصلحها)

## التشغيل في أي بيئة Flutter (IDE أو سطر الأوامر)
1. أنشئ هيكل المنصات مرة واحدة داخل المجلد:  flutter create . --platforms=android,windows
   (لا يستبدل lib/ ولا pubspec.yaml؛ إن سأل عن الاستبدال فاحتفظ بملفاتنا)
2. flutter pub get
3. flutter run
- أندرويد: في android/app/build.gradle اجعل minSdkVersion 21 على الأقل (مطلوب لـ SQLCipher).

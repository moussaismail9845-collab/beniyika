# فجوة المستودع مقابل الإنتاج

## ملخص
ملفات `sql/` في المستودع (قبل 2026-12-29) تُمثِّل نسخة قديمة من المخطط.
الإنتاج مُتقدِّم ومُحصَّن بأكثر مما توثِّقه الملفات.

## الفروقات المُكتشفة

### السياسات
- المستودع: ~12 سياسة
- الإنتاج: 24 سياسة على 11 جدولاً
- إضافات: `RESTRICTIVE` policies (`w_delete_admin_only`, `t_delete_permission`)، `ws_self` للـ staff، `c_admin` للـ admin

### الدوال
- المستودع: ~4 دوال
- الإنتاج: 11 دالة (شامل `advance_ticket_status_internal`)

### الفهارس
- `daily_closings_one_per_wash_day`: الإنتاج يستخدم `(wash_id, closing_day)` بدل `closing_day` فقط
- `unique_active_vehicle_per_wash`: **لا يشمل `booked`** — يُبطل الملاحظة #9 في التقرير الأصلي
- `wash_tickets_client_request_id_key`: جديد (idempotency)

## قاعدة الصيانة المستقبلية
- أي تعديل على SQL: اختبره على staging أولاً، ثم انسخه إلى `sql/` قبل التطبيق على الإنتاج.
- قبل أي migration: استعلم `pg_policies` و`pg_proc` لتأكيد الحالة الفعلية.

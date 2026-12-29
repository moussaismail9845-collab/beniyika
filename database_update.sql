-- ملف SQL لإزالة الخصم وإضافة عمود السعر للطلبات
-- 1. إزالة أي بيانات خصم قديمة
UPDATE wash_services SET discount_percent = 0;

-- 2. إضافة عمود السعر للطلبات إذا لم يكن موجوداً
ALTER TABLE wash_tickets ADD COLUMN IF NOT EXISTS service_price NUMERIC;

-- 3. تصفير أي قيم خصم في الطلبات الحالية (إن وجد)
UPDATE wash_tickets SET service_price = price WHERE service_price IS NULL;

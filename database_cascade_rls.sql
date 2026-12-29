
-- 1. Cascade constraints
ALTER TABLE wash_tickets DROP CONSTRAINT IF EXISTS wash_tickets_wash_id_fkey;
ALTER TABLE wash_tickets ADD CONSTRAINT wash_tickets_wash_id_fkey FOREIGN KEY (wash_id) REFERENCES washes(id) ON DELETE CASCADE;

ALTER TABLE wash_services DROP CONSTRAINT IF EXISTS wash_services_wash_id_fkey;
ALTER TABLE wash_services ADD CONSTRAINT wash_services_wash_id_fkey FOREIGN KEY (wash_id) REFERENCES washes(id) ON DELETE CASCADE;

ALTER TABLE customer_favorites DROP CONSTRAINT IF EXISTS customer_favorites_wash_id_fkey;
ALTER TABLE customer_favorites ADD CONSTRAINT customer_favorites_wash_id_fkey FOREIGN KEY (wash_id) REFERENCES washes(id) ON DELETE CASCADE;

-- 2. RLS Policy
DROP POLICY IF EXISTS "Allow owner to delete their wash" ON washes;
CREATE POLICY "Allow owner to delete their wash" ON washes
    FOR DELETE
    USING (auth.uid() = owner_id);

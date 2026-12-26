-- 020: retailer support inbox. Messages are tenant-owned and visible only to their retailer.
BEGIN;
CREATE TABLE IF NOT EXISTS retailer_support_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  retailer_id uuid NOT NULL REFERENCES retailers(id),
  created_by uuid NOT NULL REFERENCES users(id),
  subject text NOT NULL CHECK (length(subject) BETWEEN 3 AND 160),
  message text NOT NULL CHECK (length(message) BETWEEN 1 AND 5000),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','in_progress','resolved','closed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS retailer_support_tickets_tenant_time
  ON retailer_support_tickets(retailer_id, created_at DESC, id DESC);
GRANT SELECT, INSERT ON retailer_support_tickets TO demandly_app;
COMMIT;

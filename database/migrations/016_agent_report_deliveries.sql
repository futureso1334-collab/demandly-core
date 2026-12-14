BEGIN;
CREATE TABLE IF NOT EXISTS agent_report_deliveries (
  id bigserial PRIMARY KEY,
  report_kind text NOT NULL CHECK (report_kind IN ('daily','weekly')),
  period_start date NOT NULL,
  period_end date NOT NULL CHECK (period_end > period_start),
  recipient text NOT NULL CHECK (length(recipient) BETWEEN 3 AND 320),
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued','sending','sent','failed')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  provider_id text,
  last_error text,
  sent_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(report_kind,period_start,period_end,recipient)
);
CREATE INDEX IF NOT EXISTS agent_report_deliveries_queue
  ON agent_report_deliveries(next_attempt_at,id)
  WHERE status IN ('queued','failed');
GRANT SELECT, INSERT, UPDATE ON agent_report_deliveries TO demandly_app;
GRANT USAGE, SELECT ON SEQUENCE agent_report_deliveries_id_seq TO demandly_app;
COMMIT;

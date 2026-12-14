-- New enum values live alone: PostgreSQL cannot use a value in the transaction that adds it.
ALTER TYPE user_role   ADD VALUE IF NOT EXISTS 'partner';
ALTER TYPE user_role   ADD VALUE IF NOT EXISTS 'rider';
ALTER TYPE user_role   ADD VALUE IF NOT EXISTS 'customer';
ALTER TYPE unit_status ADD VALUE IF NOT EXISTS 'recycled';
ALTER TYPE unit_status ADD VALUE IF NOT EXISTS 'donated';
ALTER TYPE unit_status ADD VALUE IF NOT EXISTS 'lost';
ALTER TYPE entry_kind  ADD VALUE IF NOT EXISTS 'risk_contribution';
ALTER TYPE entry_kind  ADD VALUE IF NOT EXISTS 'claim_payout';

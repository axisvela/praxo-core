CREATE TABLE IF NOT EXISTS desk_draft (
  id VARCHAR(36) PRIMARY KEY,
  tenant VARCHAR(80) NOT NULL,
  author VARCHAR(80) NOT NULL,
  ticket VARCHAR(80) NOT NULL,
  proposal VARCHAR(2000) NOT NULL,
  state VARCHAR(20) NOT NULL,
  idempotency_key VARCHAR(120)
);
CREATE UNIQUE INDEX IF NOT EXISTS desk_draft_idempotency
  ON desk_draft (tenant, idempotency_key);
CREATE TABLE IF NOT EXISTS desk_audit (
  id VARCHAR(36) PRIMARY KEY,
  draft_id VARCHAR(36) NOT NULL REFERENCES desk_draft(id),
  actor VARCHAR(80) NOT NULL,
  action VARCHAR(20) NOT NULL
);

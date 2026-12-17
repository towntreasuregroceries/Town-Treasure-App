CREATE TABLE IF NOT EXISTS vault_meta (
  user_id TEXT PRIMARY KEY,
  revision INTEGER NOT NULL DEFAULT 0,
  r2_key TEXT NOT NULL,
  sha256 TEXT,
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS vault_history (
  user_id TEXT NOT NULL,
  revision INTEGER NOT NULL,
  r2_key TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (user_id, revision)
);

CREATE TABLE IF NOT EXISTS clerk_invites (
  id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  owner_email TEXT,
  owner_name TEXT NOT NULL DEFAULT 'Account owner',
  expires_at TEXT NOT NULL,
  revoked_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_clerk_invites_owner ON clerk_invites(owner_user_id);

CREATE TABLE IF NOT EXISTS staged_invoices (
  id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  submitted_by_invite_id TEXT,
  submission_key TEXT,
  clerk_name TEXT NOT NULL DEFAULT 'Clerk',
  restaurant_name TEXT NOT NULL DEFAULT 'General Wholesale',
  invoice_date TEXT NOT NULL,
  items_json TEXT NOT NULL DEFAULT '[]',
  delivery_cost REAL NOT NULL DEFAULT 0,
  other_cost REAL NOT NULL DEFAULT 0,
  total_sell REAL NOT NULL DEFAULT 0,
  total_buy REAL NOT NULL DEFAULT 0,
  photo_keys_json TEXT NOT NULL DEFAULT '[]',
  notes TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'pending',
  rejection_reason TEXT NOT NULL DEFAULT '',
  target_user_id TEXT,
  target_user_email TEXT,
  target_user_name TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_staged_owner_created ON staged_invoices(owner_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_staged_status ON staged_invoices(status);
CREATE UNIQUE INDEX IF NOT EXISTS idx_staged_invite_sub_key
  ON staged_invoices(owner_user_id, submitted_by_invite_id, submission_key)
  WHERE submitted_by_invite_id IS NOT NULL AND submission_key IS NOT NULL;

CREATE TABLE IF NOT EXISTS oscu_sequences (
  tin TEXT NOT NULL,
  bhf_id TEXT NOT NULL,
  next_invc_no INTEGER NOT NULL DEFAULT 1,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (tin, bhf_id)
);

CREATE TABLE IF NOT EXISTS oscu_items (
  tin TEXT NOT NULL,
  item_cd TEXT NOT NULL,
  item_cls_cd TEXT NOT NULL,
  item_nm TEXT NOT NULL,
  tax_ty_cd TEXT NOT NULL DEFAULT 'A',
  synced_at TEXT NOT NULL,
  PRIMARY KEY (tin, item_cd)
);

CREATE TABLE IF NOT EXISTS oscu_submissions (
  env_key TEXT NOT NULL,
  tin TEXT NOT NULL,
  bhf_id TEXT NOT NULL,
  trd_invc_no TEXT NOT NULL,
  rcpt_ty_cd TEXT NOT NULL,
  invc_no INTEGER NOT NULL,
  cu_invoice_number TEXT NOT NULL,
  rcpt_sign TEXT NOT NULL,
  intr_data TEXT NOT NULL DEFAULT '',
  sdc_date_time TEXT NOT NULL DEFAULT '',
  qr_code_url TEXT NOT NULL DEFAULT '',
  response_json TEXT NOT NULL DEFAULT '{}',
  created_at TEXT NOT NULL,
  PRIMARY KEY (env_key, tin, bhf_id, trd_invc_no, rcpt_ty_cd)
);

CREATE TABLE IF NOT EXISTS clerk_rate_limits (
  invite_id TEXT NOT NULL,
  hour_bucket TEXT NOT NULL,
  submissions INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (invite_id, hour_bucket)
);

CREATE TABLE IF NOT EXISTS staged_pod_stamps (
  docket_id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  pod_r2_key TEXT NOT NULL,
  receiver_name TEXT NOT NULL DEFAULT '',
  captured_at TEXT NOT NULL DEFAULT '',
  sha256 TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS worker_invites (
  id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  owner_email TEXT,
  owner_name TEXT NOT NULL DEFAULT 'Account owner',
  expires_at TEXT NOT NULL,
  revoked_at TEXT,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_worker_invites_owner ON worker_invites(owner_user_id);

CREATE TABLE IF NOT EXISTS ground_checklists (
  id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  invoice_id TEXT NOT NULL,
  invoice_number TEXT NOT NULL,
  restaurant_name TEXT NOT NULL DEFAULT 'General Wholesale',
  invoice_date TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE(owner_user_id, invoice_id)
);
CREATE INDEX IF NOT EXISTS idx_ground_checklists_owner_status ON ground_checklists(owner_user_id, status, updated_at DESC);

CREATE TABLE IF NOT EXISTS ground_checklist_items (
  id TEXT PRIMARY KEY,
  checklist_id TEXT NOT NULL,
  owner_user_id TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  item_name TEXT NOT NULL,
  qty REAL NOT NULL DEFAULT 1,
  unit TEXT NOT NULL DEFAULT 'kgs',
  bought_by_owner INTEGER NOT NULL DEFAULT 0,
  bought_qty REAL NOT NULL DEFAULT 0,
  bought_location TEXT NOT NULL DEFAULT '',
  bought_at TEXT NOT NULL DEFAULT '',
  delegated_to_worker INTEGER NOT NULL DEFAULT 0,
  delegated_budget REAL NOT NULL DEFAULT 0,
  delegated_amount_spent REAL NOT NULL DEFAULT 0,
  delegated_qty_bought REAL NOT NULL DEFAULT 0,
  delegated_bought_by TEXT NOT NULL DEFAULT '',
  delegated_bought_at TEXT NOT NULL DEFAULT '',
  applied_to_invoice_cost INTEGER NOT NULL DEFAULT 0,
  loaded_by_worker INTEGER NOT NULL DEFAULT 0,
  loaded_qty REAL NOT NULL DEFAULT 0,
  loaded_by_name TEXT NOT NULL DEFAULT '',
  loaded_at TEXT NOT NULL DEFAULT '',
  owner_note TEXT NOT NULL DEFAULT '',
  worker_note TEXT NOT NULL DEFAULT '',
  worker_note_by TEXT NOT NULL DEFAULT '',
  unified_retired INTEGER NOT NULL DEFAULT 0,
  repacked INTEGER NOT NULL DEFAULT 0,
  repacked_by TEXT NOT NULL DEFAULT '',
  repacked_at TEXT NOT NULL DEFAULT '',
  shortage_qty REAL NOT NULL DEFAULT 0,
  shortage_note TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_ground_checklist_items_list ON ground_checklist_items(checklist_id, sort_order ASC);

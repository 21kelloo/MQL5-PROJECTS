// Tables are created automatically on first use (CREATE ... IF NOT EXISTS).
export const SCHEMA = `
CREATE TABLE IF NOT EXISTS accounts (
  id            SERIAL PRIMARY KEY,
  login         BIGINT NOT NULL,
  server        TEXT   NOT NULL,
  name          TEXT,
  label         TEXT,
  grp           TEXT,
  company       TEXT,
  currency      TEXT,
  usd_rate      DOUBLE PRECISION DEFAULT 1,
  leverage      INTEGER,
  is_real       BOOLEAN,
  balance       DOUBLE PRECISION,
  equity        DOUBLE PRECISION,
  margin        DOUBLE PRECISION,
  free_margin   DOUBLE PRECISION,
  floating      DOUBLE PRECISION,
  day_start_balance DOUBLE PRECISION,
  day_start_equity  DOUBLE PRECISION,
  server_time   TEXT,
  ea_version    TEXT,
  prop_start_balance DOUBLE PRECISION DEFAULT 0,
  prop_daily_loss_pct DOUBLE PRECISION DEFAULT 0,
  prop_max_dd_pct DOUBLE PRECISION DEFAULT 0,
  prop_dd_trailing BOOLEAN DEFAULT FALSE,
  prop_target_pct DOUBLE PRECISION DEFAULT 0,
  peak_equity   DOUBLE PRECISION DEFAULT 0,
  last_seen     TIMESTAMPTZ,
  created_at    TIMESTAMPTZ DEFAULT now(),
  UNIQUE (login, server)
);
CREATE TABLE IF NOT EXISTS positions (
  account_id INTEGER NOT NULL, ticket BIGINT NOT NULL, symbol TEXT, type INTEGER, volume DOUBLE PRECISION,
  price_open DOUBLE PRECISION, sl DOUBLE PRECISION, tp DOUBLE PRECISION, price_current DOUBLE PRECISION,
  profit DOUBLE PRECISION, swap DOUBLE PRECISION, risk DOUBLE PRECISION, magic BIGINT, comment TEXT, time_open TIMESTAMPTZ,
  PRIMARY KEY (account_id, ticket)
);
CREATE TABLE IF NOT EXISTS orders (
  account_id INTEGER NOT NULL, ticket BIGINT NOT NULL, symbol TEXT, type INTEGER, volume DOUBLE PRECISION,
  price DOUBLE PRECISION, sl DOUBLE PRECISION, tp DOUBLE PRECISION, magic BIGINT, comment TEXT, time_setup TIMESTAMPTZ,
  PRIMARY KEY (account_id, ticket)
);
CREATE TABLE IF NOT EXISTS deals (
  account_id INTEGER NOT NULL, ticket BIGINT NOT NULL, order_ticket BIGINT, position_id BIGINT, time TIMESTAMPTZ,
  symbol TEXT, type INTEGER, entry INTEGER, volume DOUBLE PRECISION, price DOUBLE PRECISION,
  profit DOUBLE PRECISION, commission DOUBLE PRECISION, swap DOUBLE PRECISION, fee DOUBLE PRECISION,
  magic BIGINT, comment TEXT, reason INTEGER,
  PRIMARY KEY (account_id, ticket)
);
CREATE INDEX IF NOT EXISTS deals_time ON deals (account_id, time);
CREATE INDEX IF NOT EXISTS deals_pos ON deals (account_id, position_id);
CREATE TABLE IF NOT EXISTS equity_points (
  account_id INTEGER NOT NULL, t TIMESTAMPTZ NOT NULL, balance DOUBLE PRECISION, equity DOUBLE PRECISION,
  PRIMARY KEY (account_id, t)
);
CREATE TABLE IF NOT EXISTS settings (
  k TEXT PRIMARY KEY,
  v TEXT
);
CREATE TABLE IF NOT EXISTS account_public (
  account_id     INTEGER PRIMARY KEY,
  alias          TEXT,
  visible        BOOLEAN DEFAULT FALSE,
  show_money     BOOLEAN DEFAULT FALSE,
  show_history   BOOLEAN DEFAULT FALSE,
  show_positions BOOLEAN DEFAULT FALSE,
  show_prop      BOOLEAN DEFAULT FALSE,
  show_broker    BOOLEAN DEFAULT FALSE,
  archived       BOOLEAN DEFAULT FALSE,
  sort_order     INTEGER DEFAULT 0,
  updated_at     TIMESTAMPTZ DEFAULT now()
);
CREATE TABLE IF NOT EXISTS strategy_public (
  tag        TEXT PRIMARY KEY,
  name       TEXT,
  visible    BOOLEAN DEFAULT TRUE,
  updated_at TIMESTAMPTZ DEFAULT now()
);
`;

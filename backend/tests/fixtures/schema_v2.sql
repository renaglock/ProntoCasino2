
CREATE TABLE IF NOT EXISTS users (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT UNIQUE NOT NULL,
 password_hash TEXT NOT NULL, salt TEXT NOT NULL,
 role TEXT NOT NULL CHECK(role IN ('client','cashier','admin','guest')),
 active INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS sessions (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id),
 access_hash TEXT UNIQUE NOT NULL, refresh_hash TEXT UNIQUE NOT NULL,
 access_expires REAL NOT NULL, refresh_expires REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS products (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
 ingredients TEXT NOT NULL DEFAULT '', category TEXT NOT NULL,
 price INTEGER NOT NULL CHECK(price>=0), stock INTEGER NOT NULL CHECK(stock>=0),
 image_url TEXT, active INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS daily_sequences (day TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS orders (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id),
 comanda INTEGER NOT NULL, day TEXT NOT NULL, total INTEGER NOT NULL CHECK(total>=0),
 status TEXT NOT NULL CHECK(status IN ('pending','confirmed','ready','delivered')),
 pickup_code TEXT UNIQUE NOT NULL, created_at TEXT NOT NULL, delivered_at TEXT,
 UNIQUE(day,comanda)
);
CREATE TABLE IF NOT EXISTS order_items (
 order_id TEXT NOT NULL REFERENCES orders(id), product_id TEXT NOT NULL REFERENCES products(id),
 name TEXT NOT NULL, quantity INTEGER NOT NULL CHECK(quantity>0),
 unit_price INTEGER NOT NULL CHECK(unit_price>=0), PRIMARY KEY(order_id,product_id)
);
CREATE TABLE IF NOT EXISTS payments (
 order_id TEXT PRIMARY KEY REFERENCES orders(id), amount INTEGER NOT NULL,
 method TEXT NOT NULL CHECK(method='simulated'), is_simulated INTEGER NOT NULL CHECK(is_simulated=1)
);
CREATE TABLE IF NOT EXISTS idempotency_keys (
 user_id TEXT NOT NULL REFERENCES users(id), scope TEXT NOT NULL, key TEXT NOT NULL,
 fingerprint TEXT NOT NULL, order_id TEXT NOT NULL REFERENCES orders(id),
 PRIMARY KEY(user_id,scope,key)
);
CREATE TABLE IF NOT EXISTS order_events (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT REFERENCES users(id),
 order_id TEXT REFERENCES orders(id), kind TEXT NOT NULL, created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS stock_adjustments (
 id INTEGER PRIMARY KEY AUTOINCREMENT, product_id TEXT NOT NULL REFERENCES products(id),
 actor_id TEXT NOT NULL REFERENCES users(id), delta INTEGER NOT NULL, created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS orders_owner ON orders(user_id,created_at);
CREATE INDEX IF NOT EXISTS events_owner ON order_events(user_id,id);
PRAGMA user_version=1;

ALTER TABLE products ADD COLUMN offer_price INTEGER;
ALTER TABLE products ADD COLUMN offer_label TEXT NOT NULL DEFAULT '';
PRAGMA user_version=2;
